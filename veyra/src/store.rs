//! Named store ops: the ONE owner of the shell's SQLite files.
//!
//! Before this, four QML singletons each forked the `sqlite3` CLI with their
//! own schema string, `'quote'`-escaping helper, write queue and reload dance
//! (~600 lines of JS). Here each call is a name plus a JSON object, so a caller
//! never sees SQL, a table name, or a path.
//!
//! DB layout (unchanged, so existing files still open):
//!   quickshell.db    profiles, profile_selection, profile_meta, displays
//!   notifications.db notifications, launcher_usage
//!
//! Two DBs are separately saved in the same folder, so one shell write never
//! waits on a notification insert.
//!
//! ONE writer thread owns every statement: `dispatch` posts a job and waits for
//! its reply, so callers stay synchronous and the DB is touched from exactly
//! one thread. The debounce lives here too (`DEBOUNCE`), not in QML: repeated
//! `profiles.put` of the SAME id inside the window collapse into one row write
//! in one transaction, and the resulting snapshot is PUSHED to the shell
//! (`store\tprofiles\t{rows,selection,seeded}`), so no caller has to re-read the
//! DB to learn what its write did. A failed flush is logged, not pushed: the
//! `put` already answered `queued`.

use std::fs;
use std::path::PathBuf;
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Mutex, MutexGuard, OnceLock};
use std::time::Duration;

use rusqlite::Connection;
use serde_json::{json, Map, Value};

const SHELL_SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS profiles (id TEXT PRIMARY KEY, mode TEXT NOT NULL DEFAULT '',
  name TEXT NOT NULL DEFAULT '', position INTEGER NOT NULL DEFAULT 0,
  payload TEXT NOT NULL DEFAULT '{}', updated_at INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS profile_selection (mode TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS profile_meta (key TEXT PRIMARY KEY,
  value TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS displays(key TEXT PRIMARY KEY, name TEXT, description TEXT,
  make TEXT, model TEXT, serial TEXT, width INTEGER, height INTEGER, refresh REAL,
  scale REAL, transform INTEGER, x INTEGER, y INTEGER,
  is_default INTEGER, updated_at INTEGER);";

const NOTIF_SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS notifications (id INTEGER PRIMARY KEY AUTOINCREMENT,
  nid TEXT NOT NULL DEFAULT '', app TEXT NOT NULL DEFAULT '',
  app_icon TEXT NOT NULL DEFAULT '', summary TEXT NOT NULL DEFAULT '',
  body TEXT NOT NULL DEFAULT '', urgency INTEGER NOT NULL DEFAULT 1,
  desktop TEXT NOT NULL DEFAULT '', image TEXT NOT NULL DEFAULT '',
  actions TEXT NOT NULL DEFAULT '[]', ts INTEGER NOT NULL DEFAULT 0,
  UNIQUE(app, nid));
CREATE TABLE IF NOT EXISTS launcher_usage (app_id TEXT PRIMARY KEY,
  count INTEGER NOT NULL DEFAULT 0, last_used INTEGER NOT NULL DEFAULT 0);";

fn db_dir() -> PathBuf {
    if let Ok(d) = std::env::var("VEYRA_DB_DIR") {
        return PathBuf::from(d);
    }
    crate::home().join(".config/quickshell")
}

fn open(name: &str, schema: &str) -> Result<Connection, String> {
    let dir = db_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("{}: {}", name, e))?;
    let c = Connection::open(dir.join(name)).map_err(|e| format!("{}: {}", name, e))?;
    // Was `-cmd ".timeout 3000"` on every CLI fork; the two DBs share a folder
    // and the notification writer can hold notifications.db for a moment.
    c.busy_timeout(Duration::from_millis(3000))
        .map_err(|e| e.to_string())?;
    c.execute_batch(schema)
        .map_err(|e| format!("{} schema: {}", name, e))?;
    // `displays` predates the transform column and CREATE TABLE IF NOT EXISTS
    // leaves an existing file untouched; add it once. It stays NULL for rows
    // saved before this column existed, so the panel adopts the compositor's
    // live rotation instead of forcing 0. "duplicate column name" is the
    // already-migrated case, anything else is a real failure.
    if name == "quickshell.db" {
        if let Err(e) = c.execute_batch("ALTER TABLE displays ADD COLUMN transform INTEGER;") {
            if !e.to_string().contains("duplicate column name") {
                return Err(format!("quickshell.db migrate: {}", e));
            }
        }
    }
    Ok(c)
}

/// One connection per DB file, opened on first use and leaked (two entries,
/// bounded). Keyed by PATH, not by a fixed slot: a test or a `VEYRA_DB_DIR`
/// switch must never be served by a handle opened against another folder
/// ("attempt to write a readonly database" after the first folder is gone).
fn conn_for(name: &str, schema: &str) -> Result<&'static Mutex<Connection>, String> {
    static POOL: Mutex<Vec<(PathBuf, &'static Mutex<Connection>)>> = Mutex::new(Vec::new());
    let path = db_dir().join(name);
    let mut pool = POOL.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((_, m)) = pool.iter().find(|(p, _)| *p == path) {
        return Ok(m);
    }
    let m: &'static Mutex<Connection> = Box::leak(Box::new(Mutex::new(open(name, schema)?)));
    pool.push((path, m));
    Ok(m)
}

fn shell() -> Result<MutexGuard<'static, Connection>, String> {
    conn_for("quickshell.db", SHELL_SCHEMA)?
        .lock()
        .map_err(|_| "quickshell.db: lock poisoned".to_string())
}

fn notif() -> Result<MutexGuard<'static, Connection>, String> {
    conn_for("notifications.db", NOTIF_SCHEMA)?
        .lock()
        .map_err(|_| "notifications.db: lock poisoned".to_string())
}

// ── arg helpers ──────────────────────────────────────────────────────────
fn text(v: &Value, key: &str) -> String {
    match v.get(key) {
        Some(Value::String(s)) => s.clone(),
        Some(Value::Null) | None => String::new(),
        Some(other) => other.to_string(),
    }
}

fn num(v: &Value, key: &str) -> i64 {
    match v.get(key) {
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0),
        Some(Value::String(s)) => s.trim().parse().unwrap_or(0),
        _ => 0,
    }
}

fn real(v: &Value, key: &str) -> f64 {
    match v.get(key) {
        Some(Value::Number(n)) => n.as_f64().unwrap_or(0.0),
        Some(Value::String(s)) => s.trim().parse().unwrap_or(0.0),
        _ => 0.0,
    }
}

// ── dispatch ─────────────────────────────────────────────────────────────
/// Quiet window after the last coalesced write. Same 250 ms the QML debounce
/// used, now owned by the writer thread instead of every consumer.
const DEBOUNCE: Duration = Duration::from_millis(250);

struct Job {
    op: String,
    args: Value,
    reply: Sender<Result<String, String>>,
}

static WRITER: OnceLock<Sender<Job>> = OnceLock::new();
static PUSH: OnceLock<Mutex<Option<Box<dyn Fn(&str) + Send>>>> = OnceLock::new();

/// Where `store\t…` events go. Set once by `control::daemon` (the control
/// socket); a store with no sink (a one-shot CLI, a test) simply pushes
/// nowhere.
pub fn set_push(f: impl Fn(&str) + Send + 'static) {
    let slot = PUSH.get_or_init(|| Mutex::new(None));
    *slot.lock().unwrap_or_else(|e| e.into_inner()) = Some(Box::new(f));
}

fn push(line: &str) {
    let Some(slot) = PUSH.get() else { return };
    if let Some(f) = slot.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
        f(line);
    }
}

fn writer() -> &'static Sender<Job> {
    WRITER.get_or_init(|| {
        let (tx, rx) = mpsc::channel::<Job>();
        std::thread::spawn(move || run_writer(rx));
        tx
    })
}

/// Posts a job to the writer thread and waits for its answer. Ops are answered
/// in order, so a write issued later can never overtake an earlier one.
pub fn dispatch(op: &str, args: &str) -> Result<String, String> {
    let a: Value = if args.trim().is_empty() {
        json!({})
    } else {
        serde_json::from_str(args).map_err(|e| format!("bad args: {}", e))?
    };
    let (tx, rx) = mpsc::channel();
    writer()
        .send(Job {
            op: op.to_string(),
            args: a,
            reply: tx,
        })
        .map_err(|e| format!("store writer: {}", e))?;
    rx.recv().map_err(|e| format!("store writer: {}", e))?
}

fn run_writer(rx: Receiver<Job>) {
    // Coalesced `profiles.put` args, one entry per profile id.
    let mut pending: Vec<Value> = Vec::new();
    loop {
        let job = if pending.is_empty() {
            match rx.recv() {
                Ok(j) => j,
                Err(_) => return,
            }
        } else {
            match rx.recv_timeout(DEBOUNCE) {
                Ok(j) => j,
                Err(RecvTimeoutError::Timeout) => {
                    flush_puts(&mut pending);
                    continue;
                }
                Err(RecvTimeoutError::Disconnected) => return,
            }
        };
        let Job { op, args, reply } = job;
        match op.as_str() {
            // The newest write of a row wins; the reply is immediate because
            // the truth arrives as a pushed snapshot.
            "profiles.put" => {
                let id = text(&args, "id");
                match pending.iter_mut().find(|p| text(p, "id") == id) {
                    Some(slot) => *slot = args,
                    None => pending.push(args),
                }
                let _ = reply.send(Ok(json!({ "queued": true }).to_string()));
            }
            // A row that is gone must not be resurrected by a pending put, and
            // a seed replaces every row.
            "profiles.delete" => {
                let id = text(&args, "id");
                pending.retain(|p| text(p, "id") != id);
                let _ = reply.send(run_op(&op, &args));
            }
            "profiles.seed" => {
                pending.clear();
                let _ = reply.send(run_op(&op, &args));
            }
            // Explicit barrier (tests, and anything that must be on disk
            // before it continues).
            "flush" => {
                flush_puts(&mut pending);
                let _ = reply.send(Ok(json!({ "ok": true }).to_string()));
            }
            _ => {
                let _ = reply.send(run_op(&op, &args));
            }
        }
    }
}

/// Writes every pending row in ONE transaction, then pushes the snapshot. The
/// connection guard is released before the snapshot read (the same mutex).
fn flush_puts(pending: &mut Vec<Value>) {
    if pending.is_empty() {
        return;
    }
    let rows = std::mem::take(pending);
    let mut c = match shell() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("store: flush: {e}");
            return;
        }
    };
    let tx = match c.transaction() {
        Ok(t) => t,
        Err(e) => {
            eprintln!("store: flush: {e}");
            return;
        }
    };
    for a in &rows {
        if let Err(e) = put_one(&tx, a) {
            eprintln!("store: flush: {e}");
        }
    }
    if let Err(e) = tx.commit() {
        eprintln!("store: flush: {e}");
        return;
    }
    drop(c);
    if let Ok(snap) = profiles_load() {
        push(&format!("profiles\t{snap}"));
    }
}

/// One statement per op, all on the writer thread. Every result is JSON, so a
/// caller can tell a payload from an error without a second prefix.
fn run_op(op: &str, a: &Value) -> Result<String, String> {
    match op {
        "profiles.load" => profiles_load(),
        "profiles.payload" => profiles_payload(a),
        "profiles.put" => profiles_put(a),
        "profiles.select" => profiles_select(a),
        "profiles.delete" => profiles_delete(a),
        "profiles.seed" => profiles_seed(a),
        "notifications.page" => notifications_page(a),
        "notifications.put" => notifications_put(a),
        "notifications.remove" => notifications_remove(a),
        "notifications.clear" => notifications_clear(),
        "launcher.usage" => launcher_usage(),
        "launcher.bump" => launcher_bump(a),
        "displays.load" => displays_load(),
        "displays.save" => displays_save(a),
        other => Err(format!("unknown store op {}", other)),
    }
}

// ── profiles ─────────────────────────────────────────────────────────────
// Names only: the payload JSON is NOT read here (see `profiles.payload`), or
// the power panel would stall parsing every profile on first open.
fn profiles_load() -> Result<String, String> {
    let c = shell()?;
    let mut rows = Vec::new();
    {
        let mut st = c
            .prepare("SELECT id,mode,name,position FROM profiles ORDER BY mode,position")
            .map_err(|e| e.to_string())?;
        let mut q = st.query([]).map_err(|e| e.to_string())?;
        while let Some(r) = q.next().map_err(|e| e.to_string())? {
            rows.push(json!({
                "id": r.get::<_, String>(0).unwrap_or_default(),
                "mode": r.get::<_, String>(1).unwrap_or_default(),
                "name": r.get::<_, String>(2).unwrap_or_default(),
                "position": r.get::<_, i64>(3).unwrap_or(0),
            }));
        }
    }
    let mut selection = Map::new();
    {
        let mut st = c
            .prepare("SELECT mode,profile_id FROM profile_selection")
            .map_err(|e| e.to_string())?;
        let mut q = st.query([]).map_err(|e| e.to_string())?;
        while let Some(r) = q.next().map_err(|e| e.to_string())? {
            selection.insert(
                r.get::<_, String>(0).unwrap_or_default(),
                Value::String(r.get::<_, String>(1).unwrap_or_default()),
            );
        }
    }
    let seeded: i64 = c
        .query_row(
            "SELECT COUNT(*) FROM profile_meta WHERE key='seeded' AND value='1'",
            [],
            |r| r.get(0),
        )
        .unwrap_or(0);
    Ok(json!({ "rows": rows, "selection": selection, "seeded": seeded > 0 }).to_string())
}

fn profiles_payload(a: &Value) -> Result<String, String> {
    let c = shell()?;
    let raw: String = c
        .query_row(
            "SELECT payload FROM profiles WHERE id=?1",
            [text(a, "id")],
            |r| r.get(0),
        )
        .unwrap_or_else(|_| "{}".into());
    let payload: Value = serde_json::from_str(&raw).unwrap_or_else(|_| json!({}));
    Ok(json!({ "payload": payload }).to_string())
}

// `payload` absent = rename/reorder only: the editor never fetched that row, so
// writing the empty cache back would erase it. Takes a `&Connection` so the
// flush can run it inside its transaction (a `Transaction` derefs to one).
fn put_one(c: &Connection, a: &Value) -> Result<(), String> {
    let now = num(a, "updated_at");
    let now = if now > 0 {
        now
    } else {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis() as i64)
            .unwrap_or(0)
    };
    match a.get("payload") {
        Some(Value::Null) | None => {
            c.execute(
                "INSERT INTO profiles (id,mode,name,position,payload,updated_at)
                 VALUES (?1,?2,?3,?4,'{}',?5)
                 ON CONFLICT(id) DO UPDATE SET name=excluded.name,
                   position=excluded.position, updated_at=excluded.updated_at",
                rusqlite::params![
                    text(a, "id"),
                    text(a, "mode"),
                    text(a, "name"),
                    num(a, "position"),
                    now
                ],
            )
        }
        Some(p) => {
            c.execute(
                "INSERT INTO profiles (id,mode,name,position,payload,updated_at)
                 VALUES (?1,?2,?3,?4,?5,?6)
                 ON CONFLICT(id) DO UPDATE SET name=excluded.name,
                   position=excluded.position, payload=excluded.payload,
                   updated_at=excluded.updated_at",
                rusqlite::params![
                    text(a, "id"),
                    text(a, "mode"),
                    text(a, "name"),
                    num(a, "position"),
                    p.to_string(),
                    now
                ],
            )
        }
    }
    .map_err(|e| e.to_string())?;
    Ok(())
}

fn profiles_put(a: &Value) -> Result<String, String> {
    put_one(&*shell()?, a)?;
    Ok(json!({ "ok": true }).to_string())
}

// Writes answer with the WHOLE snapshot (rows + selection + seeded), so a
// caller never has to re-read the DB to learn what its write did.
fn profiles_select(a: &Value) -> Result<String, String> {
    {
        let c = shell()?;
        c.execute(
            "INSERT INTO profile_selection (mode,profile_id) VALUES (?1,?2)
             ON CONFLICT(mode) DO UPDATE SET profile_id=excluded.profile_id",
            rusqlite::params![text(a, "mode"), text(a, "id")],
        )
        .map_err(|e| e.to_string())?;
    }
    profiles_load()
}

fn profiles_delete(a: &Value) -> Result<String, String> {
    {
        let c = shell()?;
        c.execute("DELETE FROM profiles WHERE id=?1", [text(a, "id")])
            .map_err(|e| e.to_string())?;
    }
    profiles_load()
}

// First run: QML owns the preset values (it knows the Settings defaults), the
// store writes rows + selection + the `seeded` marker in ONE transaction so a
// half-seeded DB cannot exist.
fn profiles_seed(a: &Value) -> Result<String, String> {
    let mut c = shell()?;
    let tx = c.transaction().map_err(|e| e.to_string())?;
    if let Some(list) = a.get("profiles").and_then(|v| v.as_array()) {
        for p in list {
            tx.execute(
                "INSERT OR REPLACE INTO profiles (id,mode,name,position,payload,updated_at)
                 VALUES (?1,?2,?3,?4,?5,?6)",
                rusqlite::params![
                    text(p, "id"),
                    text(p, "mode"),
                    text(p, "name"),
                    num(p, "position"),
                    p.get("payload").map(|v| v.to_string()).unwrap_or_else(|| "{}".into()),
                    num(p, "updated_at"),
                ],
            )
            .map_err(|e| e.to_string())?;
        }
    }
    if let Some(sel) = a.get("selection").and_then(|v| v.as_object()) {
        for (mode, id) in sel {
            tx.execute(
                "INSERT OR REPLACE INTO profile_selection (mode,profile_id) VALUES (?1,?2)",
                rusqlite::params![mode, id.as_str().unwrap_or("")],
            )
            .map_err(|e| e.to_string())?;
        }
    }
    tx.execute(
        "INSERT OR REPLACE INTO profile_meta (key,value) VALUES ('seeded','1')",
        [],
    )
    .map_err(|e| e.to_string())?;
    tx.commit().map_err(|e| e.to_string())?;
    drop(c);
    profiles_load()
}

// ── notifications ────────────────────────────────────────────────────────
// Newest `limit` (default 100), and the prune rides along: the DB used to grow
// forever (only the in-memory list was capped).
fn notifications_page(a: &Value) -> Result<String, String> {
    let n = num(a, "limit");
    let limit = if n <= 0 { 100 } else { n.clamp(1, 500) };
    let c = notif()?;
    let mut rows = Vec::new();
    {
        let mut st = c
            .prepare(
                "SELECT nid,app,app_icon,summary,body,urgency,desktop,image,actions,ts
                 FROM notifications ORDER BY id DESC LIMIT ?1",
            )
            .map_err(|e| e.to_string())?;
        let mut q = st.query([limit]).map_err(|e| e.to_string())?;
        while let Some(r) = q.next().map_err(|e| e.to_string())? {
            rows.push(json!({
                "nid": r.get::<_, String>(0).unwrap_or_default(),
                "app": r.get::<_, String>(1).unwrap_or_default(),
                "app_icon": r.get::<_, String>(2).unwrap_or_default(),
                "summary": r.get::<_, String>(3).unwrap_or_default(),
                "body": r.get::<_, String>(4).unwrap_or_default(),
                "urgency": r.get::<_, i64>(5).unwrap_or(1),
                "desktop": r.get::<_, String>(6).unwrap_or_default(),
                "image": r.get::<_, String>(7).unwrap_or_default(),
                "actions": r.get::<_, String>(8).unwrap_or_else(|_| "[]".into()),
                "ts": r.get::<_, i64>(9).unwrap_or(0),
            }));
        }
    }
    let total: i64 = c
        .query_row("SELECT COUNT(*) FROM notifications", [], |r| r.get(0))
        .unwrap_or(0);
    if total > limit {
        let _ = c.execute(
            "DELETE FROM notifications WHERE id NOT IN
             (SELECT id FROM notifications ORDER BY id DESC LIMIT ?1)",
            [limit],
        );
    }
    Ok(json!({ "rows": rows }).to_string())
}

fn notifications_put(a: &Value) -> Result<String, String> {
    let c = notif()?;
    c.execute(
        "INSERT INTO notifications (nid,app,app_icon,summary,body,urgency,desktop,image,actions,ts)
         VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)
         ON CONFLICT(app,nid) DO UPDATE SET app_icon=excluded.app_icon,
           summary=excluded.summary, body=excluded.body, urgency=excluded.urgency,
           desktop=excluded.desktop, image=excluded.image,
           actions=excluded.actions, ts=excluded.ts",
        rusqlite::params![
            text(a, "nid"),
            text(a, "app"),
            text(a, "app_icon"),
            text(a, "summary"),
            text(a, "body"),
            num(a, "urgency"),
            text(a, "desktop"),
            text(a, "image"),
            text(a, "actions"),
            num(a, "ts"),
        ],
    )
    .map_err(|e| e.to_string())?;
    Ok(json!({ "ok": true }).to_string())
}

fn notifications_remove(a: &Value) -> Result<String, String> {
    let c = notif()?;
    c.execute(
        "DELETE FROM notifications WHERE nid=?1 AND app=?2",
        rusqlite::params![text(a, "nid"), text(a, "app")],
    )
    .map_err(|e| e.to_string())?;
    Ok(json!({ "ok": true }).to_string())
}

fn notifications_clear() -> Result<String, String> {
    let c = notif()?;
    c.execute("DELETE FROM notifications", [])
        .map_err(|e| e.to_string())?;
    Ok(json!({ "ok": true }).to_string())
}

// ── launcher usage ───────────────────────────────────────────────────────
/// Raw usage rows: the desktop module seeds its in-memory ranking cache from
/// this once and keeps it current from `launcher_bump_id`. The SQL (and the
/// connection mutex) stay here — the desktop module never sees a table name.
pub fn launcher_usage_rows() -> Result<Vec<(String, i64, i64)>, String> {
    let c = notif()?;
    let mut rows = Vec::new();
    let mut st = c
        .prepare("SELECT app_id,count,last_used FROM launcher_usage")
        .map_err(|e| e.to_string())?;
    let mut q = st.query([]).map_err(|e| e.to_string())?;
    while let Some(r) = q.next().map_err(|e| e.to_string())? {
        let id: String = r.get(0).unwrap_or_default();
        if !id.is_empty() {
            rows.push((
                id,
                r.get::<_, i64>(1).unwrap_or(0),
                r.get::<_, i64>(2).unwrap_or(0),
            ));
        }
    }
    Ok(rows)
}

fn launcher_usage() -> Result<String, String> {
    let mut counts = Map::new();
    let mut last = Map::new();
    for (id, count, at) in launcher_usage_rows()? {
        counts.insert(id.clone(), json!(count));
        last.insert(id, json!(at));
    }
    Ok(json!({ "counts": counts, "last": last }).to_string())
}

/// Counts one launch and answers the committed row. No push any more: the
/// desktop module is usage's only consumer and updates its own cache from this
/// answer, so nothing has to re-read the table to learn what the write did.
pub fn launcher_bump_id(app_id: &str) -> Result<(i64, i64), String> {
    if app_id.trim().is_empty() {
        return Err("launcher.bump: empty app_id".into());
    }
    let c = notif()?;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    c.execute(
        "INSERT INTO launcher_usage (app_id,count,last_used) VALUES (?1,1,?2)
         ON CONFLICT(app_id) DO UPDATE SET count=count+1, last_used=excluded.last_used",
        rusqlite::params![app_id, now],
    )
    .map_err(|e| e.to_string())?;
    c.query_row(
        "SELECT count,last_used FROM launcher_usage WHERE app_id=?1",
        rusqlite::params![app_id],
        |r| {
            Ok((
                r.get::<_, i64>(0).unwrap_or(0),
                r.get::<_, i64>(1).unwrap_or(0),
            ))
        },
    )
    .map_err(|e| e.to_string())
}

fn launcher_bump(a: &Value) -> Result<String, String> {
    let (count, last_used) = launcher_bump_id(&text(a, "app_id"))?;
    Ok(json!({ "count": count, "last_used": last_used }).to_string())
}

// ── displays ─────────────────────────────────────────────────────────────
fn displays_load() -> Result<String, String> {
    let c = shell()?;
    let mut map = Map::new();
    {
        let mut st = c
            .prepare(
                "SELECT key,name,description,make,model,serial,width,height,refresh,
                 scale,transform,x,y,is_default FROM displays",
            )
            .map_err(|e| e.to_string())?;
        let mut q = st.query([]).map_err(|e| e.to_string())?;
        while let Some(r) = q.next().map_err(|e| e.to_string())? {
            let key: String = r.get(0).unwrap_or_default();
            map.insert(
                key.clone(),
                json!({
                    "key": key,
                    "name": r.get::<_, String>(1).unwrap_or_default(),
                    "description": r.get::<_, String>(2).unwrap_or_default(),
                    "make": r.get::<_, String>(3).unwrap_or_default(),
                    "model": r.get::<_, String>(4).unwrap_or_default(),
                    "serial": r.get::<_, String>(5).unwrap_or_default(),
                    "width": r.get::<_, i64>(6).unwrap_or(0),
                    "height": r.get::<_, i64>(7).unwrap_or(0),
                    "refresh": r.get::<_, f64>(8).unwrap_or(0.0),
                    "scale": r.get::<_, f64>(9).unwrap_or(1.0),
                    "transform": r.get::<_, Option<i64>>(10).ok().flatten(),
                    "x": r.get::<_, i64>(11).unwrap_or(0),
                    "y": r.get::<_, i64>(12).unwrap_or(0),
                    "is_default": r.get::<_, i64>(13).unwrap_or(0),
                }),
            );
        }
    }
    Ok(json!({ "rows": map }).to_string())
}

fn displays_save(a: &Value) -> Result<String, String> {
    let mut c = shell()?;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    let tx = c.transaction().map_err(|e| e.to_string())?;
    if let Some(list) = a.get("rows").and_then(|v| v.as_array()) {
        for e in list {
            tx.execute(
                "INSERT OR REPLACE INTO displays (key,name,description,make,model,serial,
                 width,height,refresh,scale,transform,x,y,is_default,updated_at)
                 VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)",
                rusqlite::params![
                    text(e, "key"),
                    text(e, "name"),
                    text(e, "description"),
                    text(e, "make"),
                    text(e, "model"),
                    text(e, "serial"),
                    num(e, "width"),
                    num(e, "height"),
                    real(e, "refresh"),
                    real(e, "scale"),
                    num(e, "transform"),
                    num(e, "x"),
                    num(e, "y"),
                    num(e, "is_default"),
                    now,
                ],
            )
            .map_err(|e| e.to_string())?;
        }
    }
    tx.commit().map_err(|e| e.to_string())?;
    Ok(json!({ "ok": true }).to_string())
}

/// Env vars are process-global: every test that moves VEYRA_DB_DIR /
/// VEYRA_CONTROL_SOCK in one process has to take this.
#[cfg(test)]
pub(crate) static TEST_LOCK: Mutex<()> = Mutex::new(());

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profiles_roundtrip_keeps_unfetched_payloads() {
        let _guard = super::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("veyra-store-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        std::env::set_var("VEYRA_DB_DIR", &dir);

        let a = |s: &str| serde_json::from_str::<Value>(s).unwrap();
        profiles_seed(&a(r#"{"profiles":[
            {"id":"p1","mode":"balanced","name":"one","position":0,"payload":{"blur":true}},
            {"id":"p2","mode":"balanced","name":"two","position":1,"payload":{"blur":false}}
        ],"selection":{"balanced":"p1"}}"#))
        .unwrap();

        let loaded = a(&profiles_load().unwrap());
        assert_eq!(loaded["rows"].as_array().unwrap().len(), 2);
        assert_eq!(loaded["selection"]["balanced"], "p1");
        assert_eq!(loaded["seeded"], true);
        assert!(
            !loaded.to_string().contains("blur"),
            "load must not carry payloads"
        );

        // Rename-only write (no payload key) must not wipe the stored payload.
        profiles_put(&a(r#"{"id":"p1","mode":"balanced","name":"renamed","position":0}"#)).unwrap();
        assert_eq!(
            a(&profiles_payload(&a(r#"{"id":"p1"}"#)).unwrap())["payload"]["blur"],
            true
        );

        // A real payload write replaces it.
        profiles_put(&a(
            r#"{"id":"p1","mode":"balanced","name":"renamed","position":0,"payload":{"blur":false}}"#,
        ))
        .unwrap();
        assert_eq!(
            a(&profiles_payload(&a(r#"{"id":"p1"}"#)).unwrap())["payload"]["blur"],
            false
        );
        let loaded = a(&profiles_load().unwrap());
        assert_eq!(loaded["rows"][0]["name"], "renamed");

        profiles_delete(&a(r#"{"id":"p2"}"#)).unwrap();
        assert_eq!(a(&profiles_load().unwrap())["rows"].as_array().unwrap().len(), 1);

        notifications_launcher_and_displays(&dir);
        let _ = fs::remove_dir_all(&dir);
    }

    /// Existing installs have a `displays` table without `transform`; opening
    /// it must add the column (and reopening must ignore the duplicate).
    #[test]
    fn displays_old_schema_gains_transform_column() {
        let _guard = super::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("veyra-store-mig-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        std::env::set_var("VEYRA_DB_DIR", &dir);

        {
            let c = Connection::open(dir.join("quickshell.db")).unwrap();
            c.execute_batch(
                "CREATE TABLE displays(key TEXT PRIMARY KEY, name TEXT, description TEXT,
                  make TEXT, model TEXT, serial TEXT, width INTEGER, height INTEGER,
                  refresh REAL, scale REAL, x INTEGER, y INTEGER, is_default INTEGER,
                  updated_at INTEGER);
                 INSERT INTO displays(key,name,scale) VALUES('DP-1','dell',1.5);",
            )
            .unwrap();
        }

        open("quickshell.db", SHELL_SCHEMA).unwrap();
        open("quickshell.db", SHELL_SCHEMA).unwrap();

        let a = |s: &str| serde_json::from_str::<Value>(s).unwrap();
        let rows = a(&displays_load().unwrap())["rows"].clone();
        assert!(rows["DP-1"]["transform"].is_null());
        assert_eq!(rows["DP-1"]["scale"], 1.5);
        let _ = fs::remove_dir_all(&dir);
    }

    // Same process-global VEYRA_DB_DIR as the test above, so run inside it.
    fn notifications_launcher_and_displays(dir: &std::path::Path) {        std::env::set_var("VEYRA_DB_DIR", dir);
        let a = |s: &str| serde_json::from_str::<Value>(s).unwrap();

        notifications_put(&a(
            r#"{"nid":"1","app":"app","summary":"hi","body":"b","urgency":2,
                "actions":"[{\"id\":\"default\"}]","ts":123}"#,
        ))
        .unwrap();
        // Same (app,nid) updates instead of duplicating.
        notifications_put(&a(r#"{"nid":"1","app":"app","summary":"hi again"}"#)).unwrap();
        let page = a(&notifications_page(&a("{}")).unwrap());
        assert_eq!(page["rows"].as_array().unwrap().len(), 1);
        assert_eq!(page["rows"][0]["summary"], "hi again");

        notifications_remove(&a(r#"{"nid":"1","app":"app"}"#)).unwrap();
        assert_eq!(a(&notifications_page(&a("{}")).unwrap())["rows"].as_array().unwrap().len(), 0);

        launcher_bump(&a(r#"{"app_id":"kitty"}"#)).unwrap();
        // The bump answers the committed row, so the desktop module's ranking
        // cache is updated without a second read.
        let bumped = a(&launcher_bump(&a(r#"{"app_id":"kitty"}"#)).unwrap());
        assert_eq!(a(&launcher_usage().unwrap())["counts"]["kitty"], 2);
        assert_eq!(bumped["count"], 2);
        assert!(bumped["last_used"].as_i64().unwrap_or(0) > 0);

        displays_save(&a(
            r#"{"rows":[{"key":"DP-1","name":"dell","width":1920,"refresh":60.0,"transform":1,"is_default":1}]}"#,
        ))
        .unwrap();
        let rows = a(&displays_load().unwrap())["rows"].clone();
        assert_eq!(rows["DP-1"]["name"], "dell");
        assert_eq!(rows["DP-1"]["refresh"], 60.0);
        assert_eq!(rows["DP-1"]["transform"], 1);

        notifications_clear().unwrap();
    }

    /// The writer thread owns every statement, so this also proves the debounce
    /// coalesces and that the result arrives as a PUSH (no caller re-read).
    #[test]
    fn writer_coalesces_puts_and_pushes_the_snapshot() {
        let _guard = super::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("veyra-store-w-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        std::env::set_var("VEYRA_DB_DIR", &dir);

        let (tx, rx) = mpsc::channel::<String>();
        set_push(move |line| {
            let _ = tx.send(line.to_string());
        });
        let a = |s: &str| serde_json::from_str::<Value>(s).unwrap();

        // A write answers with the snapshot, so the caller never re-reads.
        let seeded = a(&dispatch(
            "profiles.seed",
            r#"{"profiles":[{"id":"p1","mode":"balanced","name":"one",
                 "position":0,"payload":{"blur":true}}],
                 "selection":{"balanced":"p1"}}"#,
        )
        .unwrap());
        assert_eq!(seeded["rows"].as_array().unwrap().len(), 1);
        assert_eq!(seeded["seeded"], true);

        // Three puts of the SAME row inside the window = one row write. None of
        // them carries a payload, so the seeded one must survive.
        for name in ["a", "b", "c"] {
            let put = format!(
                r#"{{"id":"p1","mode":"balanced","name":"{name}","position":0}}"#
            );
            assert_eq!(dispatch("profiles.put", &put).unwrap(), r#"{"queued":true}"#);
        }
        dispatch("flush", "{}").unwrap();
        let line = rx.recv_timeout(Duration::from_secs(2)).expect("no push");
        let snap = a(line.strip_prefix("profiles\t").expect("not a profiles push"));
        assert_eq!(snap["rows"][0]["name"], "c");
        assert_eq!(snap["selection"]["balanced"], "p1");
        assert_eq!(
            a(&profiles_payload(&a(r#"{"id":"p1"}"#)).unwrap())["payload"]["blur"],
            true
        );

        // A delete cancels a pending put of the same row instead of letting the
        // flush resurrect it.
        dispatch(
            "profiles.put",
            r#"{"id":"p2","mode":"balanced","name":"gone","position":1}"#,
        )
        .unwrap();
        let after = a(&dispatch("profiles.delete", r#"{"id":"p2"}"#).unwrap());
        assert_eq!(after["rows"].as_array().unwrap().len(), 1);
        dispatch("flush", "{}").unwrap();
        let rows = a(&dispatch("profiles.load", "{}").unwrap())["rows"].clone();
        assert_eq!(rows.as_array().unwrap().len(), 1, "deleted row came back");

        // `notifications.page` honours a limit and prunes to it.
        for i in 0..5 {
            let n = format!(r#"{{"nid":"{i}","app":"a","summary":"s{i}"}}"#);
            dispatch("notifications.put", &n).unwrap();
        }
        let page = a(&dispatch("notifications.page", r#"{"limit":2}"#).unwrap());
        assert_eq!(page["rows"].as_array().unwrap().len(), 2);
        assert_eq!(page["rows"][0]["summary"], "s4");
        let page = a(&dispatch("notifications.page", "{}").unwrap());
        assert_eq!(page["rows"].as_array().unwrap().len(), 2);

        let _ = fs::remove_dir_all(&dir);
    }
}
