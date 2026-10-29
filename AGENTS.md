# AGENTS.md

Quickshell config for Hyprland AND niri. Everything lives in one quickshell
configuration; the active compositor is picked at startup (`services/Session.qml`)
and only its own QML module/plugin is ever loaded.

## Rules
1. ALWAYS update this AGENTS.md after finishing work if necessary for rules and concept and tasks.
2. Component-based project. Build small reusable components; project must grow easily.
   No monolithic files. UI in `components/`, services in `services/`.
3. `qsnative` (Rust) does low-level work (read/write files, watching files).
   Communication `qsnative` <-> quickshell = Quickshell IPC (`qs ipc`).
4. BEFORE implementing any new feature, first check the Quickshell docs for a
   built-in class/type that already covers it. For tricky UI (popups, panels,
   layershell, focus/grab), read how it works in the docs FIRST, then implement.
   Docs: https://quickshell.org/docs/v0.3.0/types/
5. Do NOT test anything (no `qmllint`, no `qs` loads, no screenshots) unless
   explicitly told to. The user tests everything themselves and reports
   errors. Debug QML with `console.log` only.
6. Design philosophy: **completely round + Material Design**. Every button, row,
   chip and control is fully rounded unless a shape is explicitly required
   otherwise (popup panels, thumbnails, tracks). No square corners on
   interactive controls. Follow Material colour roles
   (`primary`/`on_primary`, `surface_container*`, `outline*`) and Material
   state layers (hover tint, selection = `primary` bg + `on_primary` text),
   elevation/transparent-frame spacing. This rule applies to all current and
   future components.
7. NEVER hardcode a corner radius. `services/Radii.qml` is the only source:
   `Radii.pill(size)` for pills/rows/buttons/chips (= `size / 2`), `Radii.fixed(v)`
   for designed px radii (panels, cards, small chips). Both are multiplied by
   `Settings.roundness` (0..1, settings window → shape), so ONE slider shapes
   the entire shell. A component that writes `radius: height / 2` or `radius: 24`
   ignores that setting and looks broken next to everything else. Border widths
   are per surface (`Settings.barBorderWidth`, `Settings.panelBorderWidth`) with
   one shared hairline colour, `Settings.borderColor`.

## Tasks
- Rust program in `qsnative/` for low-level IO (read/write files).
- `qsnative` <-> quickshell comms via Quickshell IPC (best fit for this stack).
- Read colors from `~/.config/quickshell/matugen.colors` (matugen output).
- `qsnative` watches `matugen.colors`; on change sends new colors to quickshell via `qs ipc`.
- `qsnative` reads colors when quickshell starts and sends them to quickshell.
- First UI piece: blank bar at top of the screen. [DONE]

## Concepts
- Single quickshell config for Hyprland and niri; everything in one config tree.
  Compositor-specific code lives behind `services/Session.qml` + string-URL
  `Loader`s, so a session never compiles or loads the other compositor's plugin
  (see "Workspaces" for the full rule).
- Compositor module ownership (strict): ONLY `services/session/SessionHyprland.qml`
  imports `Quickshell.Hyprland`; ONLY `services/session/SessionNiri.qml` imports
  `Niri`. Taskbar/Workspaces/PopupGrab backends never import either module
  directly. Verified with `QML_IMPORT_TRACE=1`: under niri only SessionNiri
  imports `Niri`; under a Hyprland env only the Hyprland files import
  `Quickshell.Hyprland`, and `libNiri.so` is absent from `/proc/<pid>/maps`.
- Niri has exactly ONE IPC connection per shell, owned by SessionNiri and
  exposed as `Session.ops.connection`. `TaskbarNiri`/`WorkspacesNiri` bind to
  it (no `Niri {}` of their own): each extra `Niri` instance is another socket
  pair plus a full window/workspace model re-parsing every event. Measured at 1
  screen + 1 window: 6 niri IPC fds (3 connections) -> 2 fds (1 connection).
- Compositor-only wiring is gated, not just hidden: `DismissCatcher`'s Variants
  model is empty on Hyprland (niri-only surface never exists), the `taskbar`
  `layoutsync` IpcHandler is `enabled: !Session.isNiri`.
- Night light works on BOTH compositors, one QML singleton, one daemon:
  `qsnative nightlight` binds `hyprland_ctm_control_manager_v1` (3x3 CTM) when
  the compositor advertises it, else `zwlr_gamma_control_manager_v1`
  (per-output 16-bit LUT written to a memfd). niri implements only the latter.
  Kelvin 0 = identity/off; the LUT is `linear_i * gamma * white_point` so both
  backends produce the same colour. CTM is tried first, so Hyprland keeps its
  native path and niri gets the LUT. Changes fade in the daemon: state is
  per-channel multipliers, interpolated exponentially (`fade_step`, tau 45 ms,
  commits gated by `MIN_FRAME` below), never Kelvin (fade-off would flash
  through 0K).
  Small steps (slider drag, delta < 0.12/channel) snap instantly — easing them
  made the screen trail the slider and felt laggy. QML coalesces slider writes
  to 30 Hz (`applyTimer`) and debounces the state-file fork 350 ms
  (`persistTimer`): one `sh` spawn per pixel was the drag stutter.
  HARD LIMIT: the daemon commits at most once per `MIN_FRAME` (70 ms, ~14 Hz).
  A gamma commit makes niri do a full atomic commit (~10 ms on this AMD
  laptop); at 60 Hz the compositor event loop backed up and the whole desktop
  stalled (measured niri IPC roundtrip p95 492 ms / max 598 ms during 60 Hz
  updates). With the gate: p95 10 ms / max 17 ms. Do not raise it for
  "smoother" fades — that is what caused the system-wide mouse lag.
  The daemon is started on niri too — only `kblayout` (hyprctl) is
  Hyprland-only.
- Power modes (`services/PowerMode.qml`, mode file `~/.cache/power-mode`, one
  word: `power-saver` | `balanced` | `performance`). ONE switch, three effects:
  power-profiles-daemon (ACPI platform_profile) via `PowerProfiles`, the niri
  config, and the shell's own appearance. `PowerMode.mode` is the UI source of
  truth (power panel + control center); `PowerProfiles.profile` is adopted when
  something else changes it (daemon, `powerprofilesctl`), so the panel never
  lies.
  niri has NO IPC for animations/shadow, so applying a mode = rewrite
  `~/.config/niri/power/active.kdl` (one line, `include "<mode>.kdl"`).
  ~/.config/niri/config.kdl INCLUDES power/active.kdl, so niri's config watcher
  reloads on its own — quickshell never runs `niri msg` for this (a bare
  `load-config-file` is unnecessary, and `reload-config` was removed in niri
  26.04). The three power/*.kdl files stay the per-mode content and active.kdl
  only picks one.
- Profiles = a SECOND, independent selection in the power panel's right column
  (`PowerMode.decor`, persisted in `~/.cache/power-decor`, one word `square` |
  `rounded`). It only picks the decoration set: `decorations/active.kdl` is
  rewritten with `include "<decor>.kdl"` (niri reloads it the same way —
  config.kdl includes it too). Panel labels are per mode:
  power-saver = ultra power saver (square) / moderate; balanced = productivity
  (square) / normal; performance = hard gaming (square) / smooth — so the label
  is `PowerMode.profileNames(mode)[index]` while `selected` always compares the
  decoration (`index === 0` ⇔ square), which keeps the choice consistent when
  the mode changes.
  HARD GAMING (performance + square) writes niri's POWER-SAVER include AND
  applies the same shell rule (`PowerMode.lite` = saver || hardGaming drives
  BOTH the niri include and `Settings.shadowsEnabled`/`animationsEnabled`): the
  compositor animations/shadow cost GPU for no gameplay value, while p-p-d
  still gets performance. That is `PowerMode.niriMode` (mode unless
  performance+square), used ONLY for power/active.kdl — `~/.cache/power-mode`
  keeps the real mode word, so `powerprofilesctl` and the panel stay honest.
  square ALSO pins the bar: it sets `Settings.floatLocked = true` (setBarFloating
  ignores calls while locked, settings window + power panel toggle go dim) and
  `setBarFloating(false)`; rounded unlocks and restores the captured value. Same
  boot caveat as power-saver: no capture when the shell STARTS in square/at the
  saver, plus the `Startup.warm` re-apply.
  The panel's floating toggle reuses `components/Networking/IconButton.qml`
  (it grew `baseColor` for the selected fill and dims/ignores clicks when
  disabled) with the Nerd Font glyphs `\u{f10ac}` md-dock_window (floating) and
  `\u{f1513}` md-dock_top (sticky).
  power-saver ALSO flips `Settings.shadowsEnabled` + `Settings.animationsEnabled`
  off through the normal setters (so the settings window shows the same state),
  and restores the captured previous values when leaving the mode. The capture
  is skipped when the shell BOOTS in power-saver: those flags in settings.json
  were written by a previous saver run, not by the user. `Startup.warm`
  re-applies the rule because settings.json and the mode file load
  concurrently and the former would otherwise re-enable both.
- Memory reality check (measured, niri 1920x1080, 1 window): ~660 MB RSS with
  only `libNiri` loaded; forcing the inactive-path (`Niri` backends removed)
  changes nothing measurable; `QT_QUICK_BACKEND=software` drops it to ~370 MB.
  The RAM is QtQuick scene + NVIDIA GL + bar UI, NOT the compositor
  integrations — do not "fix" compositor loading for RAM numbers.
- WiFi discovery (`services/NetworkStatus.qml`): ONE background scan runs
  `startupScanDelayMs` (2.5 s) after the shell starts (or whenever wifi becomes
  ready again) and immediately when wifi is enabled from the panel/control
  center. Quickshell's NM backend only exposes a `WifiNetwork` while
  `scanning || connected || known`, so results are cached as plain data in
  `savedNetworks` (name/security/known/last-seen strength) and the panel lists
  live + cache, groups sorted connected -> saved -> other, strongest first
  inside a group. The cache lives for the shell's lifetime; a restarted shell
  simply scans again, so nothing is persisted to disk. Opening the panel
  NEVER refreshes the list — `ensureDiscovery()` only bootstraps a scan when
  the cache is empty; the refresh button is the only update path. A tapped
  cached row stores `pendingConnect` (SSID), starts a scan and connects when
  the network reappears (secured + unknown goes through the editor first).
- Colors source of truth = `matugen.colors`, regenerated by matugen.
- Colors singleton in QML, updated over IPC, drives entire UI theme.
- `qsnative` = persistent Rust helper (`watch`) + one-shot modes (`read`, `send`).
  QML always execs `qsnative/target/release/qsnative`, so ANY Rust change needs
  `cargo build --release` before the shell restarts — a stale binary with new
  QML silently uses different socket paths (ServerNotFoundError) and looks like
  "qsnative is not running".
- qsnative is bound ONE WAY to its shell: `ensure-daemon <pid>` (shell.qml
  passes `Quickshell.processId`) starts the detached daemon with that pid, the
  daemon polls `/proc/<pid>` and exits (all threads) when the shell is gone.
  Sockets live in `$XDG_RUNTIME_DIR/qsnative-<pid>/`, and daemon → shell pushes
  use `qs ipc --pid <pid> call …`, so a second quickshell process (another
  config/project) gets its own daemon + sockets and never receives this one's
  IPC. A `flock` on `daemon.lock` in that dir keeps it to ONE daemon per shell
  even when two `ensure-daemon` calls race. The shell does NOT watch/revive the
  daemon (deliberate, user decision): a dead daemon just leaves its clients
  retrying. Note: clipboard selection + gamma are compositor-global resources,
  so a second shell's daemon may lose those at the protocol level — the
  process/socket isolation is what this rule guarantees.
- niri popup invariant: while a `PopupBase` surface is open its
  `WlrLayershell.keyboardFocus` must not change, even when a child menu is up
  (`suspendGrab` only suspends the Hyprland grab). niri ungrabs ALL popups of a
  surface on any keyboard-focus change, so a menu died ms after opening when
  the focus dropped to `None`. Keep niri focus gated on `niriKeyboardHeld`, not
  on `grabbing`.
- Wayland text-input-v3 bookkeeping: Qt 6.12's
  `QWaylandInputContext::update()` is the only path that calls
  `disableSurface()`, and only while the surface is mapped + keyboard-focused;
  `setFocusObject()` alone does nothing when the focus WINDOW is unchanged.
  `PopupBase.close()` therefore parks focus on the plain `inputSink` AND calls
  `Qt.inputMethod.update(Qt.ImQueryAll)` before `isOpen` flips. Keep both:
  `QWaylandTextInputv3::leave()` does not clear Qt's stale `m_focusedSurface`,
  so a missing disable makes every later popup open log "Trying to enable
  <surface> but <surface> has focus" / "Trying to disable ... 0x0 is focused".
- SNI watcher warning is silenced on purpose at the top of `shell.qml`
  (`QT_LOGGING_RULES` pragma): Telegram re-registers a tray item from a bus
  connection that is already gone at boot. Remove the rule when debugging the
  tray; the other messages in that category are startup DBus failures.
- Qt 6.12 Wayland crash (upstream, NOT this config): every crash dir under
  `~/.cache/quickshell/crashes/` carries the same stack —
  `QPlatformScreen::screen()` inside
  `QWaylandWindow::calculateScreenFromSurfaceEvents()` <-
  `handleScreensChanged()` <- wayland dispatch, no QML frame. KDE 489072 /
  473020 class: Qt dereferences a `QPlatformScreen` whose `QScreen` is stale
  while a surface's output set changes. Trigger = ANY surface map/unmap cycle
  (measured: toggling one overlay crashed ~1 in 10–40 times; content swaps
  without unmap never did), and the stale pointer is planted by a monitor
  hotplug, so the crash lands on any later screen-change event. Mitigation for
  long-lived surfaces: **map ONCE, never unmap, never resize** — `visible: true`
  for the surface's whole lifetime, hide by hiding the content and shrinking
  `mask` to a 0x0 `Region` (keyboard focus goes to `None`). New
  `PanelWindow`/popup surfaces must follow the same rule, and
  `Displays.applyEntries()` diffs before applying for the same reason (an
  output reconfig churns surfaces/screens). That diff must also ignore
  position when only ONE output is connected: niri centers a lone output and
  reports its configured x/y (0,0), so a stored centered row (-960,-540)
  always looked like a change and moved the output ~1.4 s after login with
  the bar already mapped — measured crash 17 s later, on the next surface's
  first `wl_surface.enter` (notification toast / panel open, no hotplug
  involved). The settings app stays a REAL
  toplevel (`FloatingWindow`), so it must unmap when closed; instead its window
  is DESTROYED on close (`LazyLoader active: Settings.visible` in shell.qml) so
  every open creates a fresh wl_surface with an empty output list — stale
  pointers cannot accumulate in it across opens. `Settings.toggle()` also has a
  400 ms settle cooldown that restarts on every dropped toggle: holding
  super+comma fires one IPC per key repeat, and collapsing the burst to a
  single action keeps map and unmap out of the same frames (measured: rapid
  repeat crashed, open-then-wait-then-close never did). `ToastHost` and
  `RegionSelect` follow the same map-once rule now: both stay mapped for the
  shell's lifetime, idle = 0x0 `Region` mask (+ `keyboardFocus: None` and no
  freeze texture for the screenshot overlay), and the toast surface height is
  FIXED (`screen.height - barHeight - 12`) instead of following the queue —
  toasts used to map/unmap twice per notification burst, which is by far the
  most frequent map/unmap cycle and matched the observed crash rate. A
  permanently mapped surface must ALSO keep its CONTENT idle-gated: an
  always-visible buffer with an ungated child draws over everything.
  `RegionSelect`'s full-screen dim rectangle is `visible: root.selecting &&
  !root.dragging` — without the `selecting` term the 40% black scrim covered the
  entire desktop from boot and read as "screen dimmed / gamma broken" (the
  night-light LUT is identity while off, `0|100` -> `[1,1,1]`, so it was
  innocent). REAL cause of "Esc does not close the region-select":
  quickshell maps `PanelWindow.focusable` onto the SAME wlr-layer-shell
  `keyboard_interactivity` as `WlrLayershell.keyboardFocus`
  (`WlrLayershell::setFocusable(true)` calls `setKeyboardFocus(OnDemand)`), so a
  component that binds BOTH ends up with whichever binding evaluates last — here
  OnDemand. niri only focuses an on-demand surface when it MAPS it (plus pointer
  enter), and this overlay is mapped at boot with `None` for the crash rule, so
  it never got the keyboard: Esc went to the focused app (visible in the log as
  `^[` in the terminal) while Qt still reported `activeFocus` true because
  `forceActiveFocus` is local. Rule: set ONLY `WlrLayershell.keyboardFocus`
  and NEVER bind `focusable` — two writers on one layer property is
  nondeterministic. Panels "worked" with both only because they map on open,
  which niri focuses on-demand surfaces on.
  THE SAME bug stole keyboard focus at SHELL STARTUP: `PopupBase` bound
  `focusable: focusGrab` (always true) plus the keyboardFocus binding, and
  OsdPopup/TaskbarTip are PopupBase surfaces created per bar AT BOOT. When
  OnDemand won, niri focused the freshly mapped popup surface → niri reported
  NO focused window → the taskbar's focus pill was missing until the next
  focus change (the reported "pill does not follow the already focused app").
  PopupBase now writes keyboardFocus only: closed => `None` on both sessions,
  niri open => `Exclusive` (niriKeyboardHeld), Hyprland open => `OnDemand`
  (its real focus comes from HyprlandFocusGrab). ToastHost/DismissCatcher
  likewise dropped their redundant `focusable: false`.
  Diagnostic: `niri msg layers` lists every mapped layer surface with its
  `Keyboard interactivity` — the bar/wallpaper/toasts/dismiss/screenshot
  surfaces must all be `none`, popups `none` while closed and `exclusive`
  (niri) while open. Tray menus
  are the main remaining cycle (`QsMenuAnchor` creates and destroys a popup
  window per open — no way to keep it mapped), then `LockSurface` (lock/unlock),
  the `SettingsWindow` destroy/recreate, and the hotplug event itself for every
  mapped surface.
- Bar floating/sticky is drawn INSIDE the bar surface, never with layer-shell
  margins: `Bar.qml` is always full-width and flush to the top edge, and
  `BarPopup` insets the pill (`sideInset` = `Settings.barSideMargin`,
  `topInset` = `Settings.barTopGap`, radius 0 when sticky). Margins on an
  already-mapped surface are not reliably re-applied — settings load
  asynchronously AFTER the first bar frame, so a restart with
  `barFloating: false` in settings.json showed the bar inset with square
  corners (margin of the first frame kept, radius from the loaded value).
  Insetting the pill also means a floating/sticky toggle never reconfigures
  the layer surface at all. `PopupBase.margins.top` adds
  `Settings.barTopGap` itself for the same reason (`bar.margins` is 0 now).
  `PopupBase.seatShiftFor()` must also map the anchor item through the
  SURFACE `contentItem`, not through `anchorContentItem` (the pill): base-local
  x is `barSideMargin` px right of the screen x, so mapping base-local coords
  directly seated every tray panel that far LEFT of its icon in floating mode.
  A floating <-> sticky switch animates in BarPopup: pill `width`/`height`,
  `y` (the top gap — a plain property, NOT an anchored margin, which is not
  animatable) and the root `radius` (pill + shadow read it) all ease 260 ms
  OutCubic, gated on `ready` so the startup frame is instant. The first bar
  item's horizontal inset is `Bar.contentInset` = `(barHeight - round(barHeight
  * 0.56))/2`, i.e. exactly the vertical gap WorkspaceStrip leaves around its
  pills — a fixed 8 px only matched at the default 36 and looked lopsided at
  other bar heights.
- Settings persistence race: UI setters write in memory immediately, then
  `schedulePersist()` debounces 300 ms and forks `qsnative settings set`. The
  qsnative side POLLS the file once a second and pushes its snapshot back with
  `qs ipc call settings update` — a forked process, so the push can carry
  values from BEFORE a change and land right after it, reverting a checkbox the
  user just clicked (it flipped and flipped back; retrying eventually won).
  `schedulePersist()` therefore stamps `localChangeAt`, and the IPC `update`
  handler ignores pushes for `pushGuardMs` (2.5 s) after it. External edits
  still arrive through the FileView watch, which always reads the CURRENT
  file — never gate that path.
- Drag interactions that live inside a Flickable (settings window rows) must set
  `preventStealing: true` on their MouseArea: otherwise the Flickable steals the
  grab as soon as the pointer leaves the thin hit strip, and the drag dies
  mid-gesture (`SliderRow` was unusable that way). `keepMouseGrab` is NOT a
  MouseArea property (Flickable/MultiPointTouchArea only) — using it breaks the
  whole config load.
- Notifications (`services/Notifications.qml` + `components/Notifications/`)
  semantics, learned from dux-shell:
  - The sender's `expireTimeout` wins over our 5 s default. Quickshell exposes
    the freedesktop value in **seconds** (`-1` = server default, `0` = never),
    so the entry converts with `* 1000`; Critical + resident never count down.
    A sticky toast has `timeout === 0`, which also hides the countdown bar.
  - Duplicate burst guard: identical app+summary+body within `dedupBurstMs`
    (4 s) bumps the existing record (promotes it to the list top, restarts its
    countdown unless hovered) and the new notification is dropped via
    `tracked = false` — the server closes it itself when the handler returns.
  - `transient` = toast only: no panel row, no DB, owned by `ephemeral` and
    released (`releaseEphemeral`: `removing` first, then destroy) once the
    toast is gone, so nothing leaks a tracked Notification.
  - Critical bypasses DND; everything else is recorded but not toasted.
  - Waiting toasts are capped (`maxQueue` 12, oldest waiting dropped, record
    kept) and eviction prefers a toast the pointer is not on.
  - History is capped at 100 rows in BOTH directions: the in-memory list trims
    (and destroys the dropped records) and the SQLite load prunes
    `id NOT IN (... LIMIT 100)`. Before this the DB grew forever.
  - The panel is keyboard driven (no text field): ↑/↓/Home/End move a
    `selectedIndex`, Enter = `open()` (default action else raise app), Delete =
    remove. Rows show the selection as a primary outline.

- Shape + borders are global: `Settings.roundness` (0..1) multiplies every
  radius through `services/Radii.qml` (`Radii.pill` / `Radii.fixed`), and the
  bar/panel border widths come from `Settings.barBorderWidth` /
  `panelBorderWidth` with the shared `Settings.borderColor` (translucent
  `outline_variant`). PopupBase consumes them as defaults
  (`radius: Radii.fixed(32)`, `contentBorderWidth: Settings.panelBorderWidth`,
  `contentBorderColor: Settings.borderColor`) so a derived popup can still
  override its own shape. BarPopup's pill reads `Radii.pill(barHeight)` while
  floating and 0 while sticky (sticky = the square look the decoration profile
  asks for).

- Startup staging (`services/Startup.qml`): the bar + wallpaper come FIRST.
  Anything not needed for the first frames must hang off `Startup.warm`
  (~0.8 s) or `Startup.settled` (~3 s, chained 2.2 s after warm so a slow
  battery cold-build cannot fire it with the first frame), or be loaded on
  demand by its owner — never run unconditionally at boot. Current split:
  - `PopupHost` lazy-loads every panel via `Loader source:` on first open
    (Prevents compiling/instantiating all 13 panels per bar at startup and
    keeps each panel alive afterwards, so state survives closing).
  - `MimeApps` indexes on the settings MIME tab (`ensureIndex()`), not at
    boot. `Launcher` does its index/usage-schema on first panel open
    (`ensureReady()`); its terminal lookup runs on `Startup.warm` because the
    taskbar tooltip's "open in terminal" action reads `Launcher.terminal`
    without opening the launcher. `NetworkStatus` probes `nmcli` on first
    network-panel open.
  - `Notifications` defers its schema+history read to `Startup.warm` (one
    sqlite3 fork, and queued writes are flushed once the table exists); the
    NotificationServer still registers at boot.
  - `Osd` backlight detection + `udevadm` wait for `Startup.warm`; the
    screencopy pre-warm waits for `Startup.settled` (heavy GPU capture).
  - First-frame file reads use `FileView`, not a process fork: colors
    (`matugen.colors`), settings, wallpaper state, night-light state. The
    greeter wallpaper republish is deferred 3 s.
  - `Displays` schema+rows and `Launcher` usage schema+rows are each a single
    `sqlite3` fork instead of two chained processes.
  - NEVER put `PRAGMA` (or any row-emitting statement) in a `sqlite3 -json`
    command that is parsed by `JSON.parse`: `-json` prints one array PER
    statement, so `PRAGMA busy_timeout=3000` prefixed `[{"timeout":3000}]`
    onto the SELECT array and the parse threw — the launcher usage counts
    silently loaded as empty and reset on every restart. Set the timeout with
    `-cmd ".timeout 3000"` (prints nothing); `CREATE TABLE` is fine.
  Rule for new work: if it is only needed when the user opens something, make
  it lazy in that panel/service; if it is preparatory, gate it on a
  `Startup` phase. Do not reintroduce eager panel instances or boot-time
  forks.



