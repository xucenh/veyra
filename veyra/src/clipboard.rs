//! Native clipboard-history manager for Hyprland.
//!
//! Quickshell cannot observe the clipboard in the background: its
//! `Quickshell.clipboardText` is empty unless a quickshell window is focused,
//! and there is no clipboard-watch type. So this binds the Wayland
//! `ext_data_control_manager_v1` protocol directly (the same protocol
//! wl-clipboard uses) and becomes the clipboard manager:
//!
//!   - watches the regular selection and, on every change, drains the offer to
//!     a cache file and records it in SQLite (text + PNG images),
//!   - sets the selection on demand when the UI asks to re-copy an entry.
//!
//! It runs as a persistent daemon (the selection it serves only stays alive
//! while the client is alive, and history must survive shell reloads). QML talks
//! to it over a Unix socket; a single-instance guard keeps shell reloads from
//! stacking daemons.

use std::io::{Read, Write};
use std::os::fd::{AsFd, AsRawFd};
use std::os::raw::{c_int, c_short, c_ulong};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use rusqlite::{params, Connection as Sql};
use sha1::{Digest, Sha1};

use wayland_client::globals::{registry_queue_init, GlobalList, GlobalListContents};
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, QueueHandle};

use wayland_protocols::ext::data_control::v1::client::{
    ext_data_control_device_v1::{self, ExtDataControlDeviceV1},
    ext_data_control_manager_v1::{self, ExtDataControlManagerV1},
    ext_data_control_offer_v1::{self, ExtDataControlOfferV1},
    ext_data_control_source_v1::{self, ExtDataControlSourceV1},
};

const MAX_CAPTURE_BYTES: u64 = 64 * 1024 * 1024;
const MAX_ENTRIES: i64 = 200;
const SNIPPET_CHARS: usize = 500;

const MIME_TEXT: &str = "text/plain;charset=utf-8";
const MIME_IMAGE: &str = "image/png";

// ── Paths ───────────────────────────────────────────────────────────────────

fn socket_path() -> PathBuf {
    if let Ok(p) = std::env::var("VEYRA_CLIPBOARD_SOCK") {
        return PathBuf::from(p);
    }
    // Per-shell instance dir: another quickshell process gets its own dir.
    crate::instance_dir().join("veyra-clipboard.sock")
}

fn cache_dir() -> PathBuf {
    if let Ok(dir) = std::env::var("QS_CLIPBOARD_CACHE_DIR") {
        return PathBuf::from(dir);
    }
    let base = std::env::var("XDG_CACHE_HOME").unwrap_or_else(|_| {
        let home = std::env::var("HOME").unwrap_or_else(|_| ".".into());
        format!("{home}/.cache")
    });
    PathBuf::from(base).join("quickshell").join("clipboard")
}

fn db_path() -> PathBuf {
    let home = std::env::var("HOME").unwrap_or_else(|_| ".".into());
    PathBuf::from(home)
        .join(".config/quickshell")
        .join("notifications.db")
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// Collapse a text payload to a single-line snippet for the list view. Tabs and
/// newlines are replaced because a tab is our socket field delimiter.
fn snippet_of(text: &str) -> String {
    text.chars()
        .take(SNIPPET_CHARS)
        .map(|c| {
            if c == '\n' || c == '\r' || c == '\t' {
                ' '
            } else {
                c
            }
        })
        .collect()
}

// ── libc poll (no extra deps) ───────────────────────────────────────────────

#[repr(C)]
struct PollFd {
    fd: c_int,
    events: c_short,
    revents: c_short,
}

extern "C" {
    fn poll(fds: *mut PollFd, nfds: c_ulong, timeout: c_int) -> c_int;
}

const POLLIN: c_short = 0x0001;

fn poll_fds(fds: &mut [PollFd], timeout_ms: i32) {
    if fds.is_empty() {
        return;
    }
    unsafe {
        poll(fds.as_mut_ptr(), fds.len() as c_ulong, timeout_ms);
    }
}

// ── Database ────────────────────────────────────────────────────────────────

fn open_db() -> Result<Sql, String> {
    let path = db_path();
    let conn = Sql::open(&path).map_err(|e| format!("open {}: {e}", path.display()))?;
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS clipboard (\
            id INTEGER PRIMARY KEY AUTOINCREMENT,\
            ctype TEXT NOT NULL DEFAULT 'text',\
            snippet TEXT NOT NULL DEFAULT '',\
            sha1 TEXT NOT NULL DEFAULT '',\
            file TEXT NOT NULL DEFAULT '',\
            ts INTEGER NOT NULL DEFAULT 0);",
    )
    .map_err(|e| format!("schema: {e}"))?;
    Ok(conn)
}

// ── Daemon state ────────────────────────────────────────────────────────────

struct Clip {
    manager: ExtDataControlManagerV1,
    // Bound seats (kept alive) and their data devices.
    seats: Vec<wl_seat::WlSeat>,
    devices: Vec<ExtDataControlDeviceV1>,
    // The offer currently selected, and the MIME types it advertises.
    cur_offer: Option<ExtDataControlOfferV1>,
    cur_mimes: Vec<String>,
    // Offer and MIME list being described by the interleaved
    // data_offer -> offer* -> selection sequence. Held so the offer proxy
    // survives until the selection event names it.
    pending_offer: Option<ExtDataControlOfferV1>,
    pending_mimes: Vec<String>,
    // An offer queued for capture after the current event batch settles.
    capture: Option<ExtDataControlOfferV1>,
    // Our own live selection source and the bytes it serves back on paste.
    live_source: Option<ExtDataControlSourceV1>,
    serve_mime: String,
    serve_bytes: Vec<u8>,
    // When we last set the selection ourselves. The compositor echoes it back
    // as an offer; capturing that would deadlock (the source we must serve from
    // is on this same blocked thread), so selections arriving within this window
    // of our own set_selection are skipped. Dedupe-by-sha1 covers the rest.
    last_set: Option<Instant>,
    // Connected QML clients (one `\n`-delimited command per line). Option so a
    // client can be taken out while a command runs without holding a second
    // mutable borrow of `state`.
    clients: Vec<Option<UnixStream>>,
    // Set when the history changed; flushed as one `sync` line to every client
    // once no client is checked out (a checked-out client would be skipped, and
    // it is usually the one that caused the change).
    sync_pending: bool,
    db: Sql,
    cache: PathBuf,
}

fn flush_sync(state: &mut Clip) {
    if !state.sync_pending {
        return;
    }
    state.sync_pending = false;
    let mut dead: Vec<usize> = Vec::new();
    for (i, c) in state.clients.iter_mut().enumerate() {
        if let Some(c) = c {
            if c.write_all(b"sync\n").is_err() {
                dead.push(i);
            }
        }
    }
    for i in dead.into_iter().rev() {
        state.clients.swap_remove(i);
    }
}

// ── Selection events ────────────────────────────────────────────────────────

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for Clip {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _data: &GlobalListContents,
        _conn: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wl_registry::Event::Global {
            name,
            interface,
            version,
        } = event
        {
            if interface == "wl_seat" {
                let seat: wl_seat::WlSeat = registry.bind(name, version.min(7), qh, ());
                let dev = state.manager.get_data_device(&seat, qh, ());
                state.seats.push(seat);
                state.devices.push(dev);
            }
        }
    }
}

impl Dispatch<wl_seat::WlSeat, ()> for Clip {
    fn event(
        _state: &mut Self,
        _proxy: &wl_seat::WlSeat,
        _event: wl_seat::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ExtDataControlManagerV1, ()> for Clip {
    fn event(
        _state: &mut Self,
        _proxy: &ExtDataControlManagerV1,
        _event: ext_data_control_manager_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ExtDataControlDeviceV1, ()> for Clip {
    // `data_offer` creates a new ext_data_control_offer_v1 object; without this
    // specialization wayland-rs panics ("Missing event_created_child").
    wayland_client::event_created_child!(Clip, ExtDataControlDeviceV1, [
        ext_data_control_device_v1::EVT_DATA_OFFER_OPCODE =>
            (ExtDataControlOfferV1, ()),
    ]);

    fn event(
        state: &mut Self,
        _proxy: &ExtDataControlDeviceV1,
        event: ext_data_control_device_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        match event {
            ext_data_control_device_v1::Event::DataOffer { id } => {
                // New offer being described; its MIME types follow as `offer`
                // events, then the `selection` event names it.
                state.pending_offer = Some(id);
                state.pending_mimes.clear();
            }
            ext_data_control_device_v1::Event::Selection { id } => {
                state.pending_offer = None; // the event owns the handle now
                                            // Drop the previous selection offer.
                if let Some(old) = state.cur_offer.take() {
                    old.destroy();
                }
                state.capture = None;
                match id {
                    Some(offer) => {
                        // Our own just-set selection echoed back: skip it (see
                        // last_set). Also drop the pending MIME list.
                        let recent = state
                            .last_set
                            .map(|t| t.elapsed() < std::time::Duration::from_millis(400))
                            .unwrap_or(false);
                        if recent {
                            state.pending_mimes.clear();
                            offer.destroy();
                            return;
                        }
                        state.cur_mimes = std::mem::take(&mut state.pending_mimes);
                        state.cur_offer = Some(offer.clone());
                        state.capture = Some(offer);
                    }
                    None => {
                        state.cur_mimes.clear();
                    }
                }
            }
            ext_data_control_device_v1::Event::Finished => {}
            ext_data_control_device_v1::Event::PrimarySelection { .. } => {
                // Primary selection is intentionally not tracked.
            }
            _ => {}
        }
    }
}

impl Dispatch<ExtDataControlOfferV1, ()> for Clip {
    fn event(
        state: &mut Self,
        _proxy: &ExtDataControlOfferV1,
        event: ext_data_control_offer_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        if let ext_data_control_offer_v1::Event::Offer { mime_type } = event {
            state.pending_mimes.push(mime_type);
        }
    }
}

impl Dispatch<ExtDataControlSourceV1, ()> for Clip {
    fn event(
        state: &mut Self,
        proxy: &ExtDataControlSourceV1,
        event: ext_data_control_source_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        match event {
            ext_data_control_source_v1::Event::Send { mime_type, fd } => {
                // A paste request for our current selection: stream the bytes.
                if mime_type == state.serve_mime || state.serve_mime.is_empty() {
                    let mut file = std::fs::File::from(fd);
                    let _ = file.write_all(&state.serve_bytes);
                }
            }
            ext_data_control_source_v1::Event::Cancelled => {
                // Replaced by a newer selection; the object is now inert.
                proxy.destroy();
                if state.live_source.as_ref() == Some(proxy) {
                    state.live_source = None;
                    state.serve_bytes.clear();
                    state.serve_mime.clear();
                }
            }
            _ => {}
        }
    }
}

// ── Capture ─────────────────────────────────────────────────────────────────

fn pick_mime(mimes: &[String], want: &str) -> Option<String> {
    mimes.iter().find(|m| m.as_str() == want).cloned()
}

fn read_offer(
    conn: &Connection,
    offer: &ExtDataControlOfferV1,
    mime: &str,
) -> Result<Vec<u8>, String> {
    let (read_end, write_end) = std::io::pipe().map_err(|e| format!("pipe: {e}"))?;
    offer.receive(mime.to_string(), write_end.as_fd());
    // Flush so the source sees the request; the payload arrives over the pipe,
    // not the wayland socket, so no roundtrip is needed. Drop our copy of the
    // write end so read_to_end sees EOF once the source closes its side.
    // ponytail: blocks the single-threaded daemon for the transfer (clipboard
    // payloads are small); move to an async read if huge/slow sources matter.
    conn.flush().map_err(|e| format!("flush: {e}"))?;
    drop(write_end);

    let mut buf = Vec::new();
    read_end
        .take(MAX_CAPTURE_BYTES)
        .read_to_end(&mut buf)
        .map_err(|e| format!("read offer: {e}"))?;
    Ok(buf)
}

/// Drain the selected offer into the cache + DB, then tell clients to refresh.
fn capture_offer(state: &mut Clip, conn: &Connection, offer: ExtDataControlOfferV1) {
    // Prefer plain text; fall back to a PNG image.
    let text_mime = state
        .cur_mimes
        .iter()
        .filter(|m| m.starts_with("text/plain"))
        .min_by_key(|m| m.len())
        .cloned();
    let image_mime = pick_mime(&state.cur_mimes, MIME_IMAGE);

    let (ctype, ext, bytes) = if let Some(m) = text_mime {
        match read_offer(conn, &offer, &m) {
            Ok(b) => ("text", "txt", b),
            Err(e) => {
                eprintln!("veyra clipboard: text capture: {e}");
                return;
            }
        }
    } else if let Some(m) = image_mime {
        match read_offer(conn, &offer, &m) {
            Ok(b) => ("image", "png", b),
            Err(e) => {
                eprintln!("veyra clipboard: image capture: {e}");
                return;
            }
        }
    } else {
        return; // nothing we handle
    };

    if bytes.is_empty() {
        return;
    }

    let sha = format!("{:x}", Sha1::digest(&bytes));
    if let Err(e) = std::fs::create_dir_all(&state.cache) {
        eprintln!("veyra clipboard: cache dir: {e}");
        return;
    }
    let file = format!("{sha}.{ext}");
    if let Err(e) = std::fs::write(state.cache.join(&file), &bytes) {
        eprintln!("veyra clipboard: write cache: {e}");
        return;
    }

    let snippet = if ctype == "text" {
        snippet_of(&String::from_utf8_lossy(&bytes))
    } else {
        String::new()
    };

    // Re-copying the same content bumps it to the top instead of duplicating.
    let res = state
        .db
        .execute("DELETE FROM clipboard WHERE sha1 = ?1", params![sha]);
    if let Err(e) = res {
        eprintln!("veyra clipboard: dedupe: {e}");
    }
    if let Err(e) = state.db.execute(
        "INSERT INTO clipboard (ctype, snippet, sha1, file, ts) VALUES (?1, ?2, ?3, ?4, ?5)",
        params![ctype, snippet, sha, file, now_ms()],
    ) {
        eprintln!("veyra clipboard: insert: {e}");
        return;
    }
    trim_history(state);

    state.sync_pending = true;
}

/// Cap history at MAX_ENTRIES rows and drop cache files no row references.
fn trim_history(state: &mut Clip) {
    let orphan: Vec<String> = {
        let mut stmt = match state.db.prepare(
            "SELECT file FROM clipboard WHERE id NOT IN \
             (SELECT id FROM clipboard ORDER BY id DESC LIMIT ?1)",
        ) {
            Ok(s) => s,
            Err(_) => return,
        };
        stmt.query_map(params![MAX_ENTRIES], |r| r.get::<_, String>(0))
            .map(|rows| rows.filter_map(|r| r.ok()).collect())
            .unwrap_or_default()
    };
    for f in orphan {
        let _ = std::fs::remove_file(state.cache.join(&f));
    }
    let _ = state.db.execute(
        "DELETE FROM clipboard WHERE id NOT IN \
         (SELECT id FROM clipboard ORDER BY id DESC LIMIT ?1)",
        params![MAX_ENTRIES],
    );
}

// ── Commands from QML ───────────────────────────────────────────────────────

/// Serve the whole history to one client, then a `done` terminator.
fn send_list(state: &Clip, client: &mut UnixStream) {
    let mut stmt = match state
        .db
        .prepare("SELECT id, ctype, sha1, file, ts, snippet FROM clipboard ORDER BY id DESC")
    {
        Ok(s) => s,
        Err(_) => return,
    };
    let rows = stmt.query_map([], |r| {
        Ok((
            r.get::<_, i64>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, String>(2)?,
            r.get::<_, String>(3)?,
            r.get::<_, i64>(4)?,
            r.get::<_, String>(5)?,
        ))
    });
    let mut out = String::new();
    if let Ok(rows) = rows {
        for row in rows.flatten() {
            let (id, ctype, sha, file, ts, snippet) = row;
            out.push_str(&format!(
                "item\t{id}\t{ctype}\t{sha}\t{file}\t{ts}\t{snippet}\n"
            ));
        }
    }
    out.push_str("done\n");
    let _ = client.write_all(out.as_bytes());
}

fn do_copy(state: &mut Clip, conn: &Connection, id: i64, qh: &QueueHandle<Clip>) {
    let row = state.db.query_row(
        "SELECT ctype, file, sha1, snippet FROM clipboard WHERE id = ?1",
        params![id],
        |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
            ))
        },
    );
    let (ctype, file, sha, snippet) = match row {
        Ok(v) => v,
        Err(_) => return,
    };
    let bytes = match std::fs::read(state.cache.join(&file)) {
        Ok(b) => b,
        Err(e) => {
            eprintln!("veyra clipboard: read cache: {e}");
            return;
        }
    };
    let mime = if ctype == "image" {
        MIME_IMAGE
    } else {
        MIME_TEXT
    };

    // Re-copy bumps the row to the top. The selection echo of our own
    // set_selection is filtered by last_set, so capture_offer never sees it
    // to re-insert with a fresh id; do the same dedupe/insert here instead.
    // The cache file is unchanged (same sha1), so trim keeps it referenced.
    if let Err(e) = state
        .db
        .execute("DELETE FROM clipboard WHERE sha1 = ?1", params![sha])
    {
        eprintln!("veyra clipboard: reorder dedupe: {e}");
    }
    if let Err(e) = state.db.execute(
        "INSERT INTO clipboard (ctype, snippet, sha1, file, ts) VALUES (?1, ?2, ?3, ?4, ?5)",
        params![ctype, snippet, sha, file, now_ms()],
    ) {
        eprintln!("veyra clipboard: reorder: {e}");
    }
    trim_history(state);

    let source = state.manager.create_data_source(qh, ());
    source.offer(mime.to_string());

    // Remember what to serve before the selection event can arrive.
    state.serve_mime = mime.to_string();
    state.serve_bytes = bytes;
    state.last_set = Some(Instant::now());
    if let Some(dev) = state.devices.first() {
        dev.set_selection(Some(&source));
    }
    state.live_source = Some(source);
    if let Err(e) = conn.flush() {
        eprintln!("veyra clipboard: flush copy: {e}");
    }
    state.sync_pending = true;
}

fn handle_command(
    state: &mut Clip,
    conn: &Connection,
    qh: &QueueHandle<Clip>,
    line: &str,
    client: &mut UnixStream,
) {
    let line = line.trim_end_matches(['\r', '\n']);
    if line.is_empty() {
        return;
    }
    let mut parts = line.split('\t');
    match parts.next() {
        Some("list") => send_list(state, client),
        Some("ping") => {
            let _ = client.write_all(b"pong\n");
        }
        Some("remove") => {
            if let Some(id) = parts.next().and_then(|s| s.parse::<i64>().ok()) {
                let file: Option<String> = state
                    .db
                    .query_row(
                        "SELECT file FROM clipboard WHERE id = ?1",
                        params![id],
                        |r| r.get(0),
                    )
                    .ok();
                let _ = state
                    .db
                    .execute("DELETE FROM clipboard WHERE id = ?1", params![id]);
                if let Some(f) = file {
                    let _ = std::fs::remove_file(state.cache.join(f));
                }
                state.sync_pending = true;
            }
        }
        Some("clear") => {
            let mut files: Vec<String> = Vec::new();
            if let Ok(mut s) = state.db.prepare("SELECT file FROM clipboard") {
                if let Ok(rows) = s.query_map([], |r| r.get::<_, String>(0)) {
                    files = rows.filter_map(|r| r.ok()).collect();
                }
            }
            for f in files {
                let _ = std::fs::remove_file(state.cache.join(f));
            }
            let _ = state.db.execute("DELETE FROM clipboard", []);
            state.sync_pending = true;
        }
        Some("copy") => {
            if let Some(id) = parts.next().and_then(|s| s.parse::<i64>().ok()) {
                do_copy(state, conn, id, qh);
            }
        }
        _ => {}
    }
}

// ── Daemon loop ─────────────────────────────────────────────────────────────

fn bind_manager(
    globals: &GlobalList,
    qh: &QueueHandle<Clip>,
) -> Result<ExtDataControlManagerV1, String> {
    globals
        .bind::<ExtDataControlManagerV1, _, _>(qh, 1..=1, ())
        .map_err(|e| format!("bind ext_data_control_manager_v1: {e:?}"))
}

/// Persistent daemon. Returns Ok if another daemon already owns the socket.
pub fn daemon() -> Result<(), String> {
    let path = socket_path();

    // Single-instance guard: if something answers on the socket, a daemon is
    // already alive and owns the selection. Do not start a second one.
    if UnixStream::connect(&path).is_ok() {
        return Ok(());
    }
    let _ = std::fs::remove_file(&path);
    let listener =
        UnixListener::bind(&path).map_err(|e| format!("bind {}: {e}", path.display()))?;
    listener
        .set_nonblocking(true)
        .map_err(|e| format!("set_nonblocking: {e}"))?;

    let cache = cache_dir();
    std::fs::create_dir_all(&cache).map_err(|e| format!("cache dir: {e}"))?;
    let db = open_db()?;

    let conn = Connection::connect_to_env().map_err(|e| format!("connect wayland: {e}"))?;
    let (globals, mut event_queue) =
        registry_queue_init::<Clip>(&conn).map_err(|e| format!("registry init: {e}"))?;
    let qh = event_queue.handle();
    let manager = bind_manager(&globals, &qh)?;

    let mut state = Clip {
        manager,
        seats: Vec::new(),
        devices: Vec::new(),
        cur_offer: None,
        cur_mimes: Vec::new(),
        pending_offer: None,
        pending_mimes: Vec::new(),
        capture: None,
        live_source: None,
        serve_mime: String::new(),
        serve_bytes: Vec::new(),
        last_set: None,
        clients: Vec::new(),
        sync_pending: false,
        db,
        cache,
    };

    // registry_queue_init consumes the initial registry events itself, so the
    // Dispatch<WlRegistry> handler never sees the pre-existing globals. Enumerate
    // them from the returned list (same as nightlight) and bind each seat.
    for g in globals.contents().clone_list() {
        if g.interface == "wl_seat" {
            let seat: wl_seat::WlSeat = globals.registry().bind(g.name, g.version.min(7), &qh, ());
            let dev = state.manager.get_data_device(&seat, &qh, ());
            state.seats.push(seat);
            state.devices.push(dev);
        }
    }

    // First roundtrip: the device gets its initial selection event (and the
    // offer's MIME list) once the seat bind lands.
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("roundtrip: {e}"))?;
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("roundtrip: {e}"))?;

    // Ignore whatever is already on the clipboard at startup: it was set before
    // we existed. Only capture selections that arrive from here on.
    state.capture = None;

    eprintln!("veyra clipboard: daemon ready");
    let listener_fd = listener.as_raw_fd();

    loop {
        while let Ok((stream, _)) = listener.accept() {
            let _ = stream.set_nonblocking(true);
            state.clients.push(Some(stream));
        }

        // Service client commands before waiting on wayland so a fresh client's
        // `list` is answered promptly. Take the client out so its mutable borrow
        // does not overlap `&mut state` inside handle_command.
        let mut dead: Vec<usize> = Vec::new();
        let n_clients = state.clients.len();
        for i in 0..n_clients {
            let Some(mut client) = state.clients[i].take() else {
                continue;
            };
            let mut buf = [0u8; 1024];
            match client.read(&mut buf) {
                Ok(0) => dead.push(i),
                Ok(n) => {
                    if let Ok(text) = std::str::from_utf8(&buf[..n]) {
                        for line in text.lines() {
                            handle_command(&mut state, &conn, &qh, line, &mut client);
                        }
                    }
                    state.clients[i] = Some(client);
                }
                Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                    state.clients[i] = Some(client);
                }
                Err(_) => dead.push(i),
            }
        }
        for i in dead.into_iter().rev() {
            state.clients.swap_remove(i);
        }
        // All clients are checked back in; deliver any pending history change.
        flush_sync(&mut state);

        let guard = match conn.prepare_read() {
            Some(g) => g,
            None => {
                if let Err(e) = event_queue.dispatch_pending(&mut state) {
                    eprintln!("veyra clipboard: dispatch: {e}");
                    break;
                }
                continue;
            }
        };

        let wayland_fd = guard.connection_fd().as_raw_fd();
        let mut fds = vec![PollFd {
            fd: wayland_fd,
            events: POLLIN,
            revents: 0,
        }];
        fds.push(PollFd {
            fd: listener_fd,
            events: POLLIN,
            revents: 0,
        });
        // Client sockets are drained non-blocking at the top of the loop; they
        // only have to be WATCHED here so a command wakes this poll instead of
        // a 10 Hz tick doing it. The raw fds are copied, so the borrow ends
        // before `state` is touched again.
        for c in state.clients.iter().flatten() {
            fds.push(PollFd {
                fd: c.as_raw_fd(),
                events: POLLIN,
                revents: 0,
            });
        }
        poll_fds(&mut fds, -1);

        if fds[0].revents & POLLIN != 0 {
            // read() consumes the guard; when the fd was not readable the guard
            // is dropped at the end of this iteration, cancelling the read.
            if let Err(e) = guard.read() {
                eprintln!("veyra clipboard: wayland read: {e}");
                break;
            }
            if let Err(e) = event_queue.dispatch_pending(&mut state) {
                eprintln!("veyra clipboard: dispatch: {e}");
                break;
            }

            // A new selection arrived in this batch: drain it now that all its
            // offer events have been dispatched. Runs on the wayland thread so
            // the offer's payload can be read over its pipe.
            if let Some(offer) = state.capture.take() {
                capture_offer(&mut state, &conn, offer);
            }
        }
    }

    let _ = std::fs::remove_file(&path);
    Ok(())
}

/// Liveness probe: only a live daemon answers `pong`; a stale socket file
/// fails here (see nightlight `ping` for why `connect()` alone is not enough).
pub fn ping() -> Result<(), String> {
    let path = socket_path();
    let mut stream =
        UnixStream::connect(&path).map_err(|e| format!("connect {}: {e}", path.display()))?;
    stream
        .set_read_timeout(Some(std::time::Duration::from_millis(500)))
        .map_err(|e| format!("set timeout: {e}"))?;
    stream
        .write_all(b"ping\n")
        .map_err(|e| format!("write: {e}"))?;
    stream.flush().map_err(|e| format!("flush: {e}"))?;
    let mut buf = [0u8; 16];
    match stream.read(&mut buf) {
        Ok(n)
            if std::str::from_utf8(&buf[..n])
                .unwrap_or("")
                .contains("pong") =>
        {
            Ok(())
        }
        Ok(_) => Err("unexpected ping reply".into()),
        Err(e) => Err(format!("read: {e}")),
    }
}
