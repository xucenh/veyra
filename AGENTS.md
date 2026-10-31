# AGENTS.md

Quickshell config for Hyprland AND niri. Everything lives in one quickshell
configuration; the active compositor is picked at startup (`services/Session.qml`)
and only its own QML module/plugin is ever loaded.

## Rules
1. ALWAYS update this AGENTS.md after finishing work if necessary for rules and concept and tasks.
2. Component-based project. Build small reusable components; project must grow easily.
   No monolithic files. UI in `components/`, services in `services/`.
3. `qsnative` (Rust) does low-level work (read/write files, watching files).
   Communication `qsnative` <-> quickshell = ONE unix socket per subsystem in
   `$XDG_RUNTIME_DIR/qsnative-<pid>/`, line protocol. `qs ipc` is shell-internal
   only (keybinds calling `panel toggle`, `settings toggle`), never the way the
   daemon talks to the shell.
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
   are ONE setting for the whole desktop: `Settings.bordersEnabled` (master
   switch, shape section), `Settings.borderWidth` (stored thickness) and
   `Settings.borderOpacity` (translucent accent vs solid). Components and niri
   read only the effective widths — `Settings.border` (panels + niri window,
   = enabled ? borderWidth : 0) and `Settings.barBorder` (bar pill only,
   = enabled ? barBorderWidth : 0), never the stored values. The tuple is shared
   by every surface (one toggle, one opacity, one colour) and there is NO
   `niriBorder` toggle: only the bar gets its own thickness, everything else
   including the compositor's window border uses `borderWidth`, which is what
   "shell and compositor are one look" means. Both width sliders are inert while
   borders are off (`enabled: Settings.bordersEnabled`) and the stored widths
   survive the toggle.
   One shared hairline colour, `Settings.borderColor` = matugen `primary` at 40%
   alpha (NOT `outline_variant` — every edge in the shell and in niri is the same
   accent). `Settings.borderOpacity` (shape section) switches transparency to
   solid on BOTH sides: `borderColor`'s alpha (shell) and `NiriLook.alphaOf()`
   (niri) — and it covers EVERY translucent niri colour, not only borders:
   borders (`66`), shadow (`a0` / `10`), insert-hint (`80`) all become `ff`.
   `NiriLook.borderAlpha` (part of `snapshot`) is what re-pushes on a flip, plus
   an explicit `Connections { target: Settings; onBorderOpacityChanged }` so a
   colour-only change can never be lost to a refactored binding chain.

## Tasks
- Rust program in `qsnative/` for low-level IO (read/write files, watch files,
  SQLite, CLI parsing).
- `qsnative` <-> quickshell comms via one unix socket per subsystem (see the
  "control socket" concept bullet). No `qs ipc` from native code.
- `matugen.colors` has exactly ONE watcher: the qsnative daemon —
  `watch::file_changed` (the ONE inotify helper, `qsnative/src/watch.rs`, shared
  with `settings.json`) watches the containing DIRECTORY (matugen may write a
  temp file and rename it, which kills a watch on the old inode), filters by
  file name, waits 5 ms for the write to finish and compares content; the push
  reaches the shell ~5 ms after the write, never on a timer. `colors.rs` only
  owns the path + parser and sends the whole palette as `colors\t<json>` over
  the control socket. `Colors.qml`
  reads the file ONCE with `FileView` for the first frame (the daemon is not up
  yet) and takes every later palette from the push — its `FileView` has no
  `watchChanges`, so there is never a second watcher. Do not add one.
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
- niri look toggles (`services/NiriLook.qml`) — quickshell OWNS the compositor
  config. `~/.config/niri` is one folder per knob with the variant files plus an
  `active.kdl` that picks one (`include "<variant>.kdl"`):
  `gaps`, `corners`, `border`, `shadow`, `blur`, `animations`. SHADOW and ANIMATIONS are not
  niri-only toggles: `Settings.shadowsEnabled` / `Settings.animationsEnabled` are
  the ONE switch each — `NiriLook` maps the `shadow` and `animations` folders
  onto them, so the bar pill, every popup, every shell Behavior and niri's own
  window shadow/animations flip together. They stay normal user toggles; the
  POWER MODES are what zero them (see the power-mode bullet), never a hardcoded
  force-off. `config.kdl` includes every
  `active.kdl` (and `shared.kdl` LAST), so niri's config watcher reloads by
  itself — quickshell never runs `niri msg` for this (`reload-config` does not
  exist in 26.04, and a bare `load-config-file` is unnecessary).
  The `Settings.niri*` booleans are the source of truth (persisted in
  settings.json, defaults mirror the current files); `NiriLook` recomputes a
  `snapshot` of the four toggles + `niriCornerRadius`/`niriBorderWidth`/
  `borderAlpha`/`niriColors`, and its change signal + `Startup.warm` schedule a
  debounced (150 ms) push that writes every `active.kdl` in ONE `sh` fork.
  ONLY `gaps` and `blur` are still niri-only toggles; `shadow`/`animations` are
  the shell's own switches and `corners`/`border` are value knobs. `focus-ring`
  and `tab-indicator` are NOT managed any more (no UI rows, no `Settings.*`
  boolean): their `active.kdl` is left exactly as it is on disk.
  An `active.kdl` ONLY ever picks a variant (`include "<variant>.kdl"`): the two
  knobs whose value is a NUMBER (corner radius) get their file
  (`corners/on.kdl`, `border/on.kdl`) REWRITTEN instead, and `active.kdl` keeps
  including it. Never write a value into an `active.kdl` — it stops being a
  picker and a later hand edit of the variant folder has no effect.
  Adding a knob = add the folder + variants in niri, one `Settings.niriX`
  boolean, one entry in `NiriLook.toggles`/`valueOf`, one `CheckRow` in the
  settings window's "niri" section. A knob whose VALUE is a number/colour goes
  in `push()` after the loop instead (corners, border, palette) and its derived
  value must be part of `snapshot`.
  WINDOW CORNER RADIUS is NOT a toggle and NOT a separate niri setting: niri
  cannot compute a radius, so `corners/on.kdl` is REWRITTEN as
  `window-rule { geometry-corner-radius round(18 * Settings.effectiveRoundness) }`
  and `active.kdl` includes it — or `include "off.kdl"` when that radius is 0.
  `effectiveRoundness` = `cornersEnabled ? roundness : 0`, i.e. the exact knob
  `Radii` multiplies every shell radius by, so the ONE "rounded corners"
  checkbox in the shape section makes both sides sharp and the one slider makes
  both sides rounder. `NiriLook.snapshot` carries `niriCornerRadius` so both the
  checkbox and the slider re-push. 18 px matches the bar pill at the default
  36 px height. Never add a `niriRadius` or `niriCorners` setting — a second
  knob would drift apart from the shell.
  WINDOW BORDER WIDTH: when `border` is on, `border/on.kdl` is REWRITTEN as
  `layout { border { on; width Settings.border } }` and `active.kdl`
  just includes it (width 0 => `include "off.kdl"`), so the window hairline is
  as thick as the panel hairline.
  NIRI PALETTE — ALL COLOURS COME FROM QUICKSHELL. `NiriLook.niriColors` builds
  the whole file (`border`, `shadow`, `tab-indicator`, `insert-hint`,
  `overview`, `recent-windows`) from the `Colors` singleton and `push()` writes
  it to `~/.config/niri/quickshell-colors.kdl`; `shared.kdl` includes THAT
  (optional=true) instead of `./matugen.kdl`. matugen's niri template may still
  emit matugen.kdl but nothing includes it — never re-add that include and never
  let a second writer touch quickshell-colors.kdl: one palette, one owner,
  rewritten from matugen.colors on every colour/toggle change and at boot
  (`niriColors` is part of `NiriLook.snapshot`).
  QML PITFALL that broke the whole niri config: never type a parameter that
  may be omitted. `function hexOf(c: color, alpha: string)` called as
  `hexOf(Colors.tertiary)` gets QML's type conversion applied to the missing
  argument, turning `undefined` into the literal STRING `"undefined"` — niri
  then saw `from="#653e00undefined"`, refused the config and silently fell back
  to defaults. `alpha` is untyped and `push()` also refuses to write a palette
  containing `undefined` (keeps the previous good file).
  Colour roles (alpha `66` = 40%): focused window = primary; niri's
  `layout.border.active-color` covers the active window of EVERY output, so it
  carries `secondary` (active on another output), `inactive-color` = `outline`,
  `urgent-color` = `error`; the keyboard-focused window is separated by a
  `window-rule { match is-focused=true; border { active-color primary } }`
  placed BEFORE `layout` (window rules are cumulative, later rules win).
  Consequence, not a bug: while a layer-shell surface (our panels, popups)
  holds the keyboard, niri reports no `is-focused` window, so the focused
  window momentarily shows the `secondary` colour.
- HYPRLAND LOOK (`services/HyprLook.qml`) — the twin of `NiriLook`, same
  Settings knobs, ZERO file writes: `~/.config/hypr` is the user's, so every
  value goes out as ONE `hyprctl eval` of a single `hl.config({...})`. Keep the
  table in `script` (its change signal is the trigger, like NiriLook.snapshot).
  `hyprctl keyword` is DEAD on this Hyprland (0.55+ Lua config): it answers
  "keyword can't work with non-legacy parsers. Use eval." — verified on the
  host. `hyprctl eval` exits non-zero and prints the Lua error for a bad table,
  which is why HyprLook logs `stderr` instead of failing silently; colours are
  `rgba(RRGGBBAA)` (alpha LAST).
  Runtime config is memory only: re-reading `hyprland.lua` (boot, `hyprctl
  reload`) throws every pushed value away, so a full push runs at
  `Startup.warm` AND on Hyprland's `configreloaded` event
  (`SessionHyprland` → `HyprLook.schedule()`). Inert on niri (`active:
  !Session.isNiri`); `NiriLook.push()` likewise returns early off-niri, so a
  Hyprland session no longer forks `sh` to rewrite `~/.config/niri`.
  Mapping: `Settings.niriGaps` → `general.gaps_in/gaps_out` (on = 5, the value
  in the user's `appearance.lua`; off = 0), `Settings.shadowsEnabled` →
  `decoration.shadow.enabled`, `Settings.niriBlur` → `decoration.blur.enabled`,
  `Settings.animationsEnabled` → `animations.enabled`, `Settings.windowCorner`
  → `decoration.rounding`, `Settings.border` → `general.border_size`, palette →
  `general.col.active_border`(primary)/`inactive_border`(outline),
  `group.col.*` (secondary/outline/error) and `decoration.shadow.color`
  (shadow @ `a0`), all through the same `alphaOf` (borderOpacity on/off).
  The window corner radius base (18 px) lives in `Settings`
  (`windowCornerBase`/`windowCorner`) and both compositors read that derived
  value, so niri's `geometry-corner-radius` and Hyprland's `decoration:rounding`
  can never disagree with `radii` or with each other.
  Consequences of one shared switch per concept, not bugs: borders on (default)
  gives Hyprland windows a `border_size` hairline even though `appearance.lua`
  says 0, and power-saver (blur/shadow/animations forced off) turns the same
  three off in Hyprland through the profile apply.
- Power modes (`services/PowerMode.qml`) own the PLATFORM switch only:
  power-profiles-daemon (ACPI platform_profile) via `PowerProfiles`.
  `PowerMode.mode` is the UI source of truth (power panel + control center) and
  is ADOPTED from `PowerProfiles.profile` at boot + on external change (daemon,
  `powerprofilesctl`), so the panel never lies and there is no mode file — the
  daemon persists the profile itself. A mode switch ALSO applies that mode's
  first appearance profile (below). Boot applies nothing: `_ready` only flips
  at `Startup.warm`, so an early p-p-d emission cannot overwrite settings.json.
- Appearance profiles (`services/Profiles.qml`) are the ONLY appearance path.
  The old `square`/`rounded` decor pair, `PowerMode.lite`/
  `ultraPerformance`, `Settings.floatLocked`, `NiriLook.applyPreset()` and all
  capture/restore bookkeeping are GONE — do not reintroduce a second knob or a
  profile layer above Settings.
  Storage = `~/.config/quickshell/quickshell.db` (profiles are shell state, not
  app data): `profiles(id, mode, name, position, payload JSON, updated_at)`
  (`values` is an SQL keyword — a column with that name makes every
  CREATE/INSERT/SELECT fail with a parse error and the whole schema silently
  disappears),
  `profile_selection(mode, profile_id)` and `profile_meta` (the `seeded` row —
  deleting every profile must not re-seed them). Reads are ONE store call
  (`profiles.load` returns rows + selection + seeded together), so the
  `UNION ALL` trick and the whole `-json`/PRAGMA class of bugs belong to the
  store, not to QML. Writes are ONE call per change (`Profiles.persist`), the
  store's writer thread coalesces repeats of the same row inside its 250 ms
  window and pushes back the snapshot, so the DB is the truth and no write path
  only mutates memory — and no QML file owns a debounce or a dirty set.
  A profile belongs to ONE mode and stores SPARSE overrides of these keys:
  `animations`, `shadows`, `blur`, `gaps`, `corners`, `roundness`, `borders`,
  `borderWidth`, `barBorderWidth`, `borderOpacity`, `barFloating`, `barHeight`,
  `barSideMargin`, and `barLayout` (`{left,center,right}` as ONE key). An
  absent key is INHERITED = left exactly as it is; inherit means "don't touch",
  NOT "restore the value that was live before" (that is the bookkeeping this
  replaced). APPLY writes the overrides into Settings and therefore into
  settings.json — no overlay, no lock; a manual settings-window edit simply
  survives until the profile is applied again. Mode switch = the mode's FIRST
  row (position 0); clicking a row selects + applies it; the selected row is
  never deletable; a mode with zero profiles applies the built-in mode defaults
  (every editable key at its default, plus the saver rule).
  POWER-SAVER is hard-locked: animations, shadows and niri blur are forced off
  for EVERY power-saver profile (`Profiles.isLocked`), their profile-editor
  rows show "forced off", and the settings window's rows for them go inert
  while the mode is active. Nothing else is locked — gaps, shape and the bar
  cost no continuous GPU.
  `rows` holds NAMES ONLY (id/mode/name/position) and is loaded at
  `Startup.warm`; the sparse payload is fetched per profile into a `payloads`
  cache the moment it is selected or opened in the editor (`ensureValues`,
  one `profiles.payload` call, then kept). NEVER read the payload JSON into the
  list: the power panel renders straight from `rows` and used to stall on the
  first open while every payload was parsed. A rename therefore sends NO
  `payload` key (`Profiles.putArgs`) — writing the empty cache back would
  erase a payload the panel never loaded (the store's `profiles_put` has two
  statements for exactly this).
  Editor = settings window tab `profiles`
  (`components/Settings/ProfileEditor.qml` + `ProfileField.qml`): mode chips,
  profile list (new profile = capture of the current desktop, delete, play =
  apply, click = edit), a per-key inherit/custom chip, and the SAME `BarEditor`
  drag canvas pointed at the profile's `barLayout` (`BarEditor.layout` +
  `moveRequested`; the bar tab handles it with `Settings.barMove`). Editing the
  ACTIVE profile applies live per change; editing any other profile only
  writes the DB row.
  First run seeds two profiles per mode from the old presets (power-saver:
  ultra power saver/moderate, balanced: productivity/normal, performance:
  ultra performance/smooth), ordered by the old `~/.cache/power-decor` word and
  selecting the matching profile, then deletes that file and writes
  `profile_meta.seeded` in the same SQL.
  The panel's floating toggle reuses `components/Networking/IconButton.qml`
  (`baseColor` for the selected fill) with the Nerd Font glyphs
  `\u{f10ac}` md-dock_window (floating) and `\u{f1513}` md-dock_top (sticky).
  It has NO lock any more.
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
- Mullvad VPN (`qsnative/src/mullvad.rs` + `services/Mullvad.qml` +
  `components/Networking/MullvadRow|MullvadPage|BypassPage|RelayTree.qml`):
  the `mullvad` CLI is the only backend — the daemon owns every setting, so
  NOTHING is persisted in settings.json and each value is read back from the
  CLI after a write. THE ADAPTER IS RUST: every CLI invocation, every parser,
  the per-relay feature sets and the status poll live in `mullvad.rs`;
  `services/Mullvad.qml` only mirrors two pushed snapshots and sends ops
  (`Store.rpc("mullvad.<op>", …)`). Twelve `Process` objects and ~300 lines of
  JS scraping (relay tree, location line, `/proc` names, 1 MB `JSON.parse`) are
  gone, so the whole StdioCollector class of bug (`onStreamFinished` firing
  after `onExited` parsed `relay update` output as a relay list and wiped the
  tree) is unrepresentable: a blocking Rust function returns the text it asked
  for. There is no JSON output in the installed CLI build (`status --json` is
  rejected), so all parsing is on the text output:
  `mullvad status` (first line = state: connected/connecting/disconnecting/
  disconnected/blocked/error, then `Relay:`, `Visible location:`),
  `mullvad relay get` (`Location: city hel, fi, hostname fi-hel-wg-101` —
  comma-separated, the country is a BARE two-letter token, so do not match
  `country xx` only), `mullvad anti-censorship get` (`mode: …`) and
  `mullvad relay list` (723-line tab-indented tree: country `Albania (al)`,
  city `\tTirana (tia) @ …`, host `\t\tal-tia-wg-001 (…) - hosted by …`).
  PROTOCOL = the anti-censorship mode (`auto|off|wireguard-port|udp2tcp|
  shadowsocks|quic|lwo`) — that is the only protocol knob left in 2026.x, there
  is no WireGuard/OpenVPN switch. Location writes go through
  `mullvad relay set location <cc> [<city>] [<hostname>]` (bare `any` clears).
  A settings write re-reads state and issues `mullvad reconnect` only if the
  tunnel still reports connected (daemon normally reconnects itself; reconnect
  while disconnected is a documented no-op). Forks are gated: nothing at boot,
  the probe (`mullvad.probe`: one PATH lookup, no `sh`, then the first reads)
  is sent at `Startup.warm` because the launcher/taskbar read `available`
  without opening anything, and the 1.5 s poll only runs between
  `mullvad.start` / `mullvad.stop` (`Mullvad.active` = network panel open). The
  poll thread sleeps between ticks and EXITS on `stop`, so a closed panel costs
  no forks and no thread. The relay tree is cached in the daemon for the
  shell's lifetime; only the refresh button runs `mullvad relay update` and
  then re-lists (`mullvad.relays {update:true}`). Every `mullvad.*` op is
  answered on its OWN thread by `control::serve` (same as `wallpapers.scan`):
  `relay update` waits for the network and `pick-window` waits for a click, and
  neither may queue `wallpaper.set`/`settings.set` behind it on the one socket.
  The daemon serializes the CLI itself with one op mutex, so a poll tick can
  never race a write. Two push kinds, both `store\t<kind>\t<json>` so the
  existing client parser is reused: `mullvad` (tunnel state, constraints,
  split-tunnel list, `relaysBusy`, `picking`, `notice`, `error`) and
  `mullvadRelays` (relay tree + the tree already FILTERED for `mode`). Relays
  are pushed only when the tree/mode/feature cache changes, and the poll
  compares the small state before pushing, so 1.5 s of identical ticks costs
  nothing. `RelayTree` flattens
  `relays` + an `expanded` key set into a plain row array (country/city rows
  carry a chevron that only expands; clicking the row selects that level), and
  auto-reveals the branch of the current constraint. `MullvadRow` in the
  network panel shows state + connect/disconnect and opens the page ONLY when
  `available && daemonUp` (binary present AND daemon answering) — no dead
  controls: a missing binary or a stopped daemon removes every Mullvad surface
  (row, page, launcher chips, taskbar row) instead of greying them out.
  `NetworkPanel.contentHeight` follows the active view through `pageItem`.
  PER-RELAY PROTOCOL SUPPORT: `mullvad relay list` prints none, and the
  `Features:` line of `mullvad status` is the ACTIVE connection's feature set
  (LAN sharing + whatever obfuscator is in use), NOT relay capability — do not
  filter on it. The daemon's cached API copy does carry it (world-readable,
  root-owned, rewritten by `mullvad relay update`, which is why the feature
  sets are rebuilt after an update): `/var/cache/mullvad-vpn/relays.json`,
  `wireguard.relays[].features.{daita,quic,lwo,lwo_v2}` where an absent/null
  key means UNSUPPORTED and `{}` (or a `{addr_in,token,domain}` object for quic)
  means supported; Shadowsocks support = non-empty `shadowsocks_extra_addr_in`.
  The adapter reads it once (`fs::read_to_string`, no `cat` fork) and keeps only
  three hostname sets, dropping the 1 MB text.
  `Mullvad.filteredRelays` is computed in RUST and pushed: `relays` minus hosts
  not in the set of the current
  `modeFeature` (only `lwo`, `quic`, `shadowsocks` filter — `udp2tcp` and
  `wireguard-port` are port-level and work everywhere, `auto`/`off` impose
  nothing), then empty cities/countries are dropped. Nothing is filtered until
  the cache is parsed, and a failed read just disables filtering. The page
  binds the tree to `filteredRelays` and prints "only relays that support
  <mode>" under it whenever a mode filter is active (Turkey, for example, has
  zero LWO relays).
  SPLIT TUNNELING has TWO mechanisms and the UI must never mix them:
  - APP RULES are the persistent one: `Settings.mullvadBypass` is a list of
    desktop-entry ids (persisted like every other setting). The daemon cannot
    store a rule — it only knows PIDs — so the LAUNCHER applies it by prefixing
    the entry's argv with `mullvad-exclude` (`Launcher.bypassFor`). Rules are
    edited ONLY in the mullvad panel's bypass tab (no launcher chip, no
    keybinding): `Settings.mullvadBypassSet(id, on)`. That tab lists the rule
    apps FIRST (bypassed before alphabetical), each row shows the app icon
    (`IconImage`, not a Text glyph), and the `ToggleSwitch` above the list is
    `Settings.mullvadBypassEnabled` — a master switch for the RULES ONLY:
    `Launcher.bypassFor` and the launcher marker AND it with `isBypassed`, so
    turning it off never disables the ctrl+enter one-shot or any live per-PID
    exclusion (taskbar toggle, niri picker). Rules stay editable (dimmed) while
    it is off.
    Ctrl+ENTER in the launcher is the one-shot: `Launcher.bypassOnce` is set by
    the panel, then consumed by that launch. The launcher has no chip for it —
    while ctrl is held every row shows the bypass glyph (`Launcher.ctrlHeld`,
    cleared on the control key's release and on reset/release, since a modifier
    alone raises no key event; the Keys handler sits on the launcher's content
    COLUMN, an ancestor of both focusables, because unhandled keys bubble to
    parents and never to siblings). The marker is hidden unless
    `Mullvad.connected` — an icon without a tunnel is noise.
    BYPASS GLYPH = `\udb80\udcfb` (U+F00FB), in the launcher row and the bypass
    page header. It is a SURROGATE PAIR: U+F0CFB, which reads almost the same in
    escaped form, is a different icon — verify against the font cmap (or reuse
    this pair) before changing it. Entries with no argv (`DesktopEntry.execute` spawns
    internally) are NOT wrapped: never let a missing `mullvad-exclude` break
    launching.
  - LIVE EXCLUSIONS are per PID and VOLATILE: `mullvad split-tunnel add <pid>`
    is forgotten when the process exits. `split-tunnel list` prints bare pids
    only, so names are read from `/proc/<pid>/comm` — in the DAEMON now
    (`mullvad.split` / `mullvad.excluded`, one op, no `sh` while-read loop).
    Every action re-reads the list and pushes the new snapshot. Every
    live-exclusion affordance is a TOGGLE (`Mullvad.togglePid` = add or delete,
    decided by `isExcluded`): the picker stops bypassing a window that is
    already bypassed, and the taskbar menu row becomes "stop bypassing vpn" with
    `state: "on"` (same on/off indicator as Floating/Pin). That menu calls
    `refreshExcluded()` on open so the toggle never acts on a stale snapshot. The bypass
    page (`BypassPage.qml`, second tab of the mullvad page) lists them and
    offers `clear all` as the escape hatch.
  The taskbar's "bypass vpn" row (menu only, only while connected) excludes an
  ALREADY RUNNING window by its OWN PID: `TaskbarStrip`'s window rows carry `pid`
  — niri from `NiriWindow.pid`, Hyprland from the raw client object
  (`lastIpcObject.pid`, i.e. the same field `hyprctl clients -j` prints; the
  wrapper type has no pid property but the object does). 0 means "unknown" and
  the row hides itself, so there is never a dead control. Matching the
  process by NAME (`pgrep -ix <app id>`) was WRONG and has been removed:
  `comm` is the executable name, rarely the app id (`brave-browser` ->
  `brave`), so it silently excluded nothing.
  The bypass page has the exact-target action (niri ONLY — Hyprland has no
  picker command, so the button does not exist there): a target-glyph button
  (`\udb81\udcfe`, U+F04FE) runs `niri msg pick-window`, which BLOCKS until a
  window is clicked and prints `PID: <n>` — that pid is excluded immediately.
  niri-only (`Session.isNiri`), hidden on Hyprland.
  The picker CANNOT run while the panel is up: the panel holds the pointer grab
  and niri's picker never sees the clicks (symptom: click a window, nothing
  happens, panel stays). `NetworkPanel.startPick()` therefore closes the host,
  waits 220 ms (`pickStart`) for the surface to release the grab, then starts
  the picker, and reopens the panel on the bypass tab when `Mullvad.picking`
  goes false — cancelled picks reopen too, and a refused pick reopens
  immediately so the panel is never lost. The bypass tab is passed back
  through `NetworkPanel.pendingTab`, consumed by the loader's `onLoaded` (the
  page object is destroyed on close).
  Children inherit the cgroup, so excluding a terminal excludes everything typed
  in it — prefer app rules.
  TASKBAR FOCUS PILL ANIMATION: `TaskbarStrip`'s pill slides (`Behavior on x`,
  240 ms OutCubic) only while `indicator.slideX` is armed, and `slideX` is
  disarmed ONLY when the strip EMPTIES (`root.count === 0`). Do not disarm it on
  every hide: Hyprland reports "no focused window" for one event roundtrip
  during a workspace switch — new workspace's windows already listed, new focus
  one frame later — and disarming there wrote the pill's new x with the Behavior
  off, so moving between workspaces with DIFFERENT window counts jumped instead
  of sliding (niri never reports that gap, so both sessions now behave the same).
- Colors source of truth = `matugen.colors`, regenerated by matugen.
- Colors singleton drives the entire UI theme; it is fed by the daemon push
  (one boot read for the first frame, see the Tasks bullet above).
- `.gitignore` groups: Rust `qsnative/target/`, machine-local runtime state
  (`settings.json`, `*.state`, `matugen.colors`), local DBs (`*.db` +
  `-journal`/`-wal`/`-shm`), editor/OS/caches. Nothing machine-local is tracked:
  `settings.json` was committed once and showed up dirty on every persist, so
  `git rm --cached settings.json` removed it. New runtime state file = add its
  pattern there, and if it was tracked, `git rm --cached` it too — editing
  `.gitignore` alone never untracks. Inline comments (`pattern  # note`) are NOT
  supported by gitignore: the `#` and everything after it becomes part of the
  pattern, so every comment sits on its OWN line.
- `qsnative` = persistent Rust daemon (control + clipboard + nightlight +
  kblayout threads) + one-shot CLI modes (`settings get|set`, `wallpaper
  get|set`, `nightlight`, `clipboard`, `kblayout`, `ensure-daemon`).
  QML always execs `qsnative/target/release/qsnative`, so ANY Rust change needs
  `cargo build --release` before the shell restarts — a stale binary with new
  QML silently uses different socket paths (ServerNotFoundError) and looks like
  "qsnative is not running".
- DISTRIBUTION of that binary (people with no Rust toolchain): the path in the
  QML (`<repo>/qsnative/target/release/qsnative`) is the ONE contract, so
  `install.sh` installs `~/.local/bin/qsnative` and then `ln -sfn`s it to that
  path. A real `cargo build --release` replaces the symlink with a file and
  wins — that is why no QML file gained a second candidate path, a runtime
  existence probe or a PATH lookup (which would also make a stale binary
  ambiguous). `.github/workflows/release.yml` builds on `ubuntu-22.04` (glibc
  2.35 floor) for tags `v*`, strips, and publishes `qsnative-x86_64-linux` +
  `.sha256`; `install.sh` fetches
  `releases/latest/download/qsnative-<arch>-linux`, verifies the checksum when
  published, and `--from-source` builds locally instead. wayland-client is
  built pure-Rust (`default-features = false`): the binary links no
  libwayland, so CI needs no apt packages. New architecture = new asset name
  in the workflow + `install.sh`'s `uname -m` case, nothing else.
- qsnative is bound ONE WAY to its shell: `ensure-daemon <pid>` (shell.qml
  passes `Quickshell.processId`) starts the detached daemon with that pid, the
  daemon polls `/proc/<pid>` and exits (all threads) when the shell is gone.
  Sockets live in `$XDG_RUNTIME_DIR/qsnative-<pid>/`, and the daemon reaches the
  shell only over the socket that shell opened (`qsnative-control.sock`), so a
  second quickshell process (another
  config/project) gets its own daemon + sockets and never receives this one's
  messages. A `flock` on `daemon.lock` in that dir keeps it to ONE daemon per shell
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
- SNI watcher warning is silenced on purpose, but NOT from QML: Telegram
  re-registers a tray item from a bus connection that is already gone at boot,
  so Quickshell's SNI watcher warns "Ignoring invalid StatusNotifierItem
  registration" once per boot. `//@ pragma Env QT_LOGGING_RULES = ...` CANNOT
  silence it — pragmas are applied inside `launch()`, while Quickshell reads
  `QT_LOGGING_RULES` earlier (`LogManager::init`, right after CLI parsing), so a
  logging-rule pragma is dead code (verified in quickshell's
  `src/launch/launch.cpp` vs `src/core/logging.cpp`; the pragma used to sit in
  `shell.qml` and the warning kept coming). The LAUNCH COMMAND owns the rule:
  `qs --log-rules quickshell.service.sni.watcher.warning=false`, set in niri
  `shared.kdl` (`spawn-sh-at-startup`) and Hyprland `autostart.lua`. A shell
  restarted by hand with a bare `qs` gets the warning back — that is the only
  reason it would reappear. Remove the flag when debugging the tray; the rest of
  that category is real startup DBus failures.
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
  long-lived surfaces: **map ONCE, never unmap, never resize** — after the
  first `visible: true` the surface lives for the shell's lifetime, hide by
  hiding the content and shrinking `mask` to a 0x0 `Region` (keyboard focus
  goes to `None`). Boot maps only what the first frame needs: wallpaper and
  bar. `PopupBase`, `ToastHost`, `DismissCatcher` and `RegionSelect` arm their
  surface on FIRST use (`property bool armed`, `visible: root.armed`) and
  never unmap it after that: every idle `PanelWindow` is its own QQuickWindow
  + GL context (its own shader compiles), and the eight boot-mapped surfaces
  were the bulk of the power-saver boot delay. Never arm on a signal that can
  go false again — that is a map/unmap cycle. New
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
  likewise dropped their redundant `focusable: false`. None of these surfaces
  is mapped at boot any more: `PopupBase` arms on first open, `ToastHost` on
  the first toast, `DismissCatcher` on the first foreign-panel catch,
  `RegionSelect` on the first region select. A closed popup owns no surface
  and no GL context.
  SCREENSHOT OVERLAY STACKING: `RegionSelect` shares the Overlay layer with
  every popup, and same-layer surfaces stack in MAP ORDER (newest on top), so
  the overlay's Variants block in `shell.qml` is the LAST window declared —
  after bars, dismiss catchers, lock surface. Declared earlier (it used to sit
  before the bars) the freeze image was painted BELOW an open panel: the panel
  stayed visible on top of the "frozen" screen and swallowed the drag until it
  was dismissed. Panels are NOT closed for a screenshot (they are frozen into
  the picture); `DismissCatcher.capturing` is gated on `!Screenshot.regionActive`
  so the other-output catcher never eats the drag or closes that panel.
  Transient xdg popups (tray menus) are ungrabbed by the overlay's keyboard
  focus change anyway. Do not move the overlay block up, and never "fix" this
  by closing panels on screenshot.
  BECAUSE every overlay arms lazily (see the crash bullet) a surface can map
  AFTER the overlay, i.e. ABOVE the freeze. `PopupBase.frozenOut` (= `Screenshot.regionActive`)
  is the compensator: while a freeze is up the popup empties its `mask`, draws
  no shell/shadow, and releases grab + keyboard focus (`grabbing` and
  `niriKeyboardHeld` both carry `!frozenOut`); `ToastHost` empties its mask and
  hides its column the same way, and `DismissCatcher.capturing` is gated on
  `!Screenshot.regionActive`. Those three gates are what let every surface be
  lazy — never drop one of them without making the overlay the last-mapped
  surface again (which would mean mapping every popup at boot).

  SEARCH FIELD FOCUS: a panel's `SearchField` needs focus FORCED when its view
  opens — the field inherits `visible`, so its own `onVisibleChanged` never
  fires and the TextInput shows no cursor (Qt draws the caret only on
  activeFocus) until something else moves focus. `SearchField.inputActive`
  (`alias input.activeFocus`) exists for that: call `focusInput()` on the view
  switch AND keep a 40 ms retry `Timer` while `visible && !inputActive`, because
  the layer surface only receives the keyboard a tick after it opens (same
  late-grant reason as `RegionSelect`). One handler per object: a second
  `onVisibleChanged` on the same item is a hard QML error ("Property value set
  multiple times") that makes the whole type unavailable — which is how a
  duplicate handler blanked the entire network panel (only the popup shadow
  drew). Merge into the existing handler instead.

  POPUP CLICK SEMANTICS (niri): dismissal is `PopupBase`'s own
  close-on-outside catcher — a `z: -1` MouseArea filling the whole surface,
  which the shell and its content sit on top of. That only works because the
  shell carries a click SINK (`shellClickSink`, a full-size MouseArea declared
  FIRST inside `shell`, i.e. under every panel item): without it a click on
  blank panel space (padding, gaps between rows, the background) fell through
  the panel item — plain Items do not consume presses — onto the catcher and
  CLOSED the panel, on left AND right click. Rule: anything that must not
  dismiss on a click needs an accepting MouseArea above the sink; never
  "fix" this by shrinking the catcher, the transparent frame around the shell
  is the only thing that should dismiss.

  Diagnostic: `niri msg layers` lists every mapped layer surface with its
  `Keyboard interactivity` — the bar/wallpaper/toasts/dismiss/screenshot
  surfaces must all be `none`, popups `none` while closed and `exclusive`
  (niri) while open. Tray menus
  are the main remaining cycle (`QsMenuAnchor` creates and destroys a popup
  window per open — no way to keep it mapped), then `LockSurface` (lock/unlock),
  the `SettingsWindow` destroy/recreate, and the hotplug event itself for every
  mapped surface.
- Bar widgets are DATA-DRIVEN and lazy (`services/BarWidgets.qml` registry +
  `components/Bar/{BarWidget,BarZone}.qml`). `Settings.barLeft/barCenter/barRight`
  are ordered id lists (persisted), everything registered but not listed is
  disabled. `BarZone` = a Row over one list; each delegate is `BarWidget`, a
  `Loader` that does `setSource(file, { barHeight })` (widgets declare
  `barHeight` as REQUIRED, so it must be an initial property) and then rebinds
  `barHeight`/`screen`/`open`/`holdActive` from registry FLAGS (`screen`, `open`,
  `hold`) and connects `clicked` only when the entry has a `panel`. Removing a
  widget from a zone destroys the delegate → the Loader → the widget object, so
  a hidden widget costs nothing (no timers, models, bindings); adding it back
  recompiles it. `Settings.barMove(id, zone, index)` is the single mutator
  (removes from all zones first, `zone ""` = hidden) and persists.
  Consequence: the bar has no fixed widget ids any more. `Bar.widgetsById`
  (merged `BarZone.widgetMap`, rebuilt when a delegate loads or the lists move)
  resolves the LIVE items for `PopupHost.anchorMap` and the taskbar tip, and
  `bar.taskbarItem` is null while the taskbar is hidden — every taskbar hook
  (TaskbarTip.taskbar, `Connections`, the holdActive menu term) is null-guarded.
  Settings tab "bar widgets" (`components/Settings/BarEditor.qml` +
  `BarZoneBox.qml` + `BarChip.qml`): three zone boxes + one "hidden" box, chips
  drag between them (MouseArea `drag.target` = ghost in editor coords,
  `preventStealing: true` so the Flickable cannot steal the gesture, drop
  computes the insert index from the pointer, same-zone drops subtract the
  dragged chip) and right-click opens an in-editor action menu (move to
  left/center/right, hide) — no popup surface, so nothing new maps/unmaps.
  While dragging, a primary-coloured INSERT LINE shows where the chip lands if
  released: `BarChip.dragMoved` (onPositionChanged while `editor.dragging ===
  kind`) → `BarEditor.previewDrop` → `{dropZone, dropIndex}` → the matching
  `BarZoneBox` draws a 3 px line at `chipsCol.y + dropY` (`dropY` = above
  chip[dropIndex], or after the last chip for -1). `resolveDrop()` returns BOTH
  indexes: `index` (post-removal, what `barMove` consumes) and `raw` (same
  pointer position in the CURRENT list, still containing the dragged chip). The
  preview MUST use `raw` — using the adjusted index drew the line one row too
  high when dragging downwards (line above B, drop landed below B). A press that
  travels < 6 px is a click, not a drop.
- Bar floating/sticky is drawn INSIDE the bar surface, never with layer-shell
  margins: `Bar.qml` is always full-width and flush to the top edge, and
  `BarPopup` insets the pill (`sideInset` = `Settings.barSideMargin` in BOTH
  states — sticky is inset but flush to the top edge, `topInset` =
  `Settings.barTopGap` floating-only). The pill is round
  (`radius = Radii.pill(barHeight)`) when floating OR sticky-with-a-side-inset;
  sticky with `barSideMargin == 0` is a full-width bar flush to the screen edge,
  so `radius` is 0 there (nothing left to round, and `BarBorder` degenerates to
  a straight bottom line). What differs is the border: floating
  uses the pill's all-round `Rectangle.border`, sticky uses
  `components/Bar/BarBorder.qml`, an SVG-stroked path that draws only the
  bottom edge + bottom corner arcs, plus the straight sides when
  `sideInset > 0` (a top hairline across the screen edge would just be a line
  on the screen). Never give the sticky bar a plain `border.width`: it strokes
  all four sides. Margins on an
  already-mapped surface are not reliably re-applied — settings load
  asynchronously AFTER the first bar frame, so a restart with
  `barFloating: false` in settings.json showed the bar inset with square
  corners (margin of the first frame kept, radius from the loaded value).
  Insetting the pill also means a floating/sticky toggle never reconfigures
  the layer surface at all. `Bar.exclusiveZone` = `barHeight + (floating ?
  barTopGap : 0)`: the strut must cover the pill's top gap too, otherwise a
  gapless niri layout starts the window at `barHeight` and the pill's bottom
  pixels sit on top of the window's first row. `PopupBase.margins.top` adds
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
- CONTROL SOCKET (`qsnative/src/control.rs` + `services/Settings.qml`) — the
  ONE bidirectional wire between the shell and the daemon. The shell connects
  once (`Socket`, retried every 1.5 s until it sticks) and the daemon answers
  and pushes on that same connection. Line format `op\tpayload`:
  `settings.set\t<json>` → `ok` / `err\t<msg>`; `wallpaper.set\t<path>` →
  `ok` / `err\t<msg>`; `ping` → `pong`; `call\t<id>\tstore.<op>\t<json>` →
  `ret\t<id>\t<json>`. The daemon broadcasts `state\t<json>` when
  settings.json changes OUTSIDE the shell and `colors\t<json>` when matugen
  rewrites the palette — both from `watch::file_changed` (ONE inotify watcher on
  the containing DIRECTORY, shared by the two files, ~5 ms end to end), never
  from a timer. It also sends one `colors` snapshot to each client the moment
  it connects, so a shell that booted before the daemon self-heals instead of
  waiting for the next matugen run. Clients ignore lines they do not handle,
  which is why every consumer can share this one socket.
  ONE OBSERVER PER FILE: `settings.json` and `matugen.colors` are watched by the
  daemon only. `Settings.qml`/`Colors.qml` `FileView`s have NO `watchChanges` —
  they exist for the first frame, before the daemon is up, and every later
  change arrives as a push. Do not re-add `watchChanges`: that is two observers
  of one file, and the shell's own inode watch dies on the temp+rename write
  anyway. A dead daemon therefore stops external edits reaching the shell until
  it is back — accepted, the same way settings writes fall back to the CLI.
  State lives in QML; the daemon owns the FILES (single writer, single watcher).
  A `Socket` with `connected: false` NEVER dials on its own: every client owns
  a `Timer { repeat: true; running: !sock.connected && Startup.daemonReady }`
  that sets `connected = true` until it sticks. `Colors.qml` shipped with
  `repeat: false` + `restart()` on `onError`, so it never connected even once
  and every palette push was dropped (symptom: matugen runs, colors never
  change). Do not "clean up" that timer.
  DIALING BEFORE THE DAEMON BINDS IS A WARNING, NOT JUST A RETRY: each attempt
  logs `quickshell.io.socket: ... QLocalSocket::ServerNotFoundError`. So the
  ONE-shot `ensure-daemon` (started at `Startup.warm`) now WAITS until every
  socket of this session answers before it exits (`main::wait_daemon`, 3 s
  cap), and the shell flips `Startup.daemonReady` in that Process's
  `onExited`. Every client timer carries `&& Startup.daemonReady`, and NO
  function may dial on its own: `NightLight.apply()` used to do
  `if (!sock.connected) sock.connected = true` and was the last boot-time
  warning — it now only dials when `daemonReady` is already true and lets
  `onConnectedChanged` push the state.
  `qs ipc call` from native code is GONE on purpose: it forked the whole `qs`
  binary per message (~22 ms measured) and that latency is what forced the old
  `pushGuardMs` wait. Two rules keep the transport honest:
  - writes set `Settings.lastSent` and the daemon records `last_written` (BEFORE
    the write, so the inotify event cannot beat the record), so a write is never
    echoed back to its author (content compare, not a timer);
    `applyExternal()` drops anything equal to `lastSent`.
  - `settings::write` is temp-file + rename, so the shell's `FileView` can
    never read a half-written document.
  A dead daemon falls back to the one-shot `qsnative settings set` /
  `qsnative wallpaper set` fork, so a daemon crash never makes settings or the
  saved wallpaper stop updating (`Settings.persistNow`, `Wallpapers.persist`).
  `wallpaper.set` is the wallpaper's normal path now — the state file is one
  `write()` on the connection the shell already holds. Clipboard and nightlight
  keep their OWN sockets: 30 Hz slider writes (`<kelvin>|100`) and the clipboard
  list protocol do not belong in the control stream.
  Adding an op = one arm in `control::handle` + one line reader in the owning
  singleton. Anything that needs request/response or an event the shell must
  hear belongs here, not in a `Process {}` fork. `QSNATIVE_CONTROL_SOCK` and
  `QSNATIVE_SETTINGS` override the paths so the socket round-trip is testable
  without a real shell (`cargo test`).
- IDLE COST — every wait loop BLOCKS; nothing wakes on a timer. Measured, not
  guessed: `nightlight` used to poll with a fixed 50 ms timeout (20 wakeups/s
  forever, ~0.2% CPU) and `clipboard` with 100 ms (10/s); both are `-1` now.
  Nightlight's timeout is exactly what the state needs: `-1` idle, 20 ms while
  easing a fade, and `MIN_FRAME - elapsed` while a commit is gated — a skipped
  commit must still land, so the gate's remainder is the wait, never a tick.
  Clipboard and `kblayout` add their CLIENT fds to the poll set before blocking
  (clients are drained non-blocking at the loop top, so the fd only has to be
  watched) and then wait forever. Control daemon: blocks in `inotify`, `accept`
  and `read`; the store writer blocks in `recv_timeout` with nothing pending.
  Only `shell_watchdog` still sleeps 1 s (`/proc/<pid>` existence — a pidfd
  would cost a raw `syscall()` for one wakeup per second).
  `control::Hub.clients` DEREGISTERS a client when its `serve` thread exits: it
  only pruned on the next push before, so a shell that reconnected often left
  ~200 dead fds in the daemon (219 fds measured) and every push wrote to all of
  them.
  QML side: no `Timer { repeat: true }` may run at idle. The survivors all carry
  a `running:` condition (socket retry, media playing, toast countdown, mullvad
  page); `Media.flipTimer` additionally gives up after `flipGiveUpMs` (3 s),
  because a player that never re-pushes Position (mpd-mpris can sit silent for
  minutes) kept that 10 Hz timer alive for the whole session.
- STORE (`qsnative/src/store.rs` + `services/Store.qml`) — the ONE owner of the
  SQLite files. Four QML singletons used to fork the `sqlite3` CLI, each with
  its own schema string, `'quote'` helper, write queue and reload dance (~600
  lines of JS); a caller now sends a NAME plus a JSON object and gets JSON
  back, and no QML file contains SQL, a table name or a DB path.
  Two DBs stay separate (`quickshell.db` = profiles +
  profile_selection/meta + displays, `notifications.db` = notifications +
  launcher_usage); one connection each, opened lazily behind a `Mutex`, and
  touched from exactly ONE writer thread (`dispatch` posts a job and waits for
  its reply, so callers stay synchronous).
  Transport = the control socket's request/response envelope
  `call\t<id>\tstore.<op>\t<json>` → `ret\t<id>\t<json>`, so several ops can be
  in flight and out-of-order replies cannot confuse callers. `store.` is the
  wire namespace (`Store.call` adds it, the daemon strips it), so a mistyped op
  can never reach `settings.set`; `Store.rpc(op, …)` is the same client with NO
  prefix, for namespaced non-SQL ops (`mime.index`, …). Store ops answer
  `{"error": …}` instead of `err\t`, and `Store.call` logs it WITHOUT running the
  callback: a failed `profiles.load` must never look like an empty DB and
  trigger a reseed.
  Connections are pooled per DB PATH (leaked `Mutex<Connection>`, two entries),
  not per fixed slot, so switching `QSNATIVE_DB_DIR` can never be served by a
  handle opened against the old folder.
  Ops: `profiles.load|payload|put|select|delete|seed`, `notifications.page|
  put|remove|clear`, `launcher.usage|bump`, `displays.load|save`, plus `flush`
  (writer barrier). `notifications.page` takes an optional `limit`
  (default 100, clamped 1..=500) and prunes to the same number.
  ONE DEBOUNCE, IN THE WRITER THREAD: repeated `profiles.put` of the SAME id
  inside 250 ms collapse into one row write, and the whole batch is one
  transaction. Such a put answers `{"queued":true}` immediately and the result
  arrives as a PUSH — `store\tprofiles\t{rows,selection,seeded}` on the same
  socket (`control::daemon` installs `store::set_push`), consumed by
  `Store.on("profiles", …)` → `Profiles.gotRows`. So NO caller re-reads after a
  write, and `Profiles.qml` has no dirty set, no flush timer and no `flush()`.
  `profiles.select|delete|seed` run immediately and ANSWER with the same
  snapshot instead of pushing (`Profiles.remove`/`seed` consume it directly).
  A pending put is CANCELLED by a delete of the same id and dropped entirely by
  a seed, or the flush would resurrect a deleted row. A failed flush is
  `eprintln!`ed, never pushed: the put already answered `queued`.
  Rules learned the hard way:
  - `Store.call` BUFFERS its line while the socket is down and re-sends the
    unacked lines on connect: the daemon is spawned at `Startup.warm`, and a
    boot-time read (`displays.load`) would otherwise vanish silently. Re-sent
    writes must stay idempotent (they are: upserts and INSERT OR REPLACE) —
    `launcher.bump` is the one non-idempotent op and a double bump on a rare
    reconnect just counts one launch twice, which is not worth a dedupe layer.
  - schema belongs to the store, so no caller needs a "db ready" flag or a
    pre-schema write queue. Notifications' old `writeQueue`/`dbReady` pair is
    GONE for that reason; a notification arriving before the history read now
    persists straight away.
  - a write either carries the whole payload or NO `payload` key: the store's
    `profiles_put` has a rename-only statement for the absent case, which is
    the only guard against a never-fetched profile being blanked.
  - seeding stays in QML (`Profiles.seedArgs`, it knows the Settings defaults)
    but is ONE `profiles.seed` transaction in the store, so the `seeded` marker
    cannot be written without the rows.
  `QSNATIVE_DB_DIR` overrides the folder for tests.
- MIME (`qsnative/src/mime.rs` + `services/MimeApps.qml`) — the XDG index and
  the `mimeapps.list` writes are Rust. No QML file reads or writes that file
  any more: `mime.index` answers `{rows:[{mime,desc,exts,handlers,sysDefault}],
  defaults:{mime:id}}` in ONE round trip, and `mime.setDefault {mime,id}` /
  `mime.resetDefault {mime}` answer with the defaults they just parsed. This
  replaced ~100 lines of Python embedded in a QML string array (forked with
  `python3 -c`, 11 ms to start, ~1100 XML files + `globs2` + `*.desktop` +
  `mimeinfo.cache`, printed as tab-delimited rows for JS to re-split) plus two
  more inline scripts patching the list, and the writer Process/queue that
  followed them. The half that writes now sits next to the half that reads, so
  a write cannot produce a file the parser cannot read.
  Reached through `Store.rpc` (the store's socket without the `store.` prefix);
  the daemon routes `mime.` ops on the control connection's own thread, never
  the store's writer thread — the index walks ~1100 files.
  `setDefault` is NOT optimistic: the socket round trip is ~0.2 ms, so the UI
  waits for the reply instead of guessing and self-correcting afterwards.
  Lazy contract unchanged: `SettingsWindow` calls `ensureIndex()` when the MIME
  tab opens (never at boot); `rebuildEntries()` (desktop ids for live
  names/icons) still runs at boot because it is cheap.
  The Rust side refuses mime/id values containing whitespace, `=`, `;` or `/`
  — they are written into a `key=value` line. Env overrides for the fixture
  test: `QSNATIVE_MIME_DIR`, `QSNATIVE_MIME_APPS` (colon list; the same dirs
  are searched for `mimeinfo.cache`, later one wins) and `QSNATIVE_MIMEAPPS`.
- WALLPAPER SCAN (`qsnative/src/wallpapers.rs` + `services/Wallpapers.qml`) —
  the picker no longer holds a `sh -c` scanner. The daemon does `read_dir`, the
  thumbnail cache key, the `magick` forks and the prune; QML only renders
  `{thumb, orig, name}` rows. Cache key = `sha1(path|mtime|SIZE)` — size is in
  it because two images can share a path and a one-second mtime, which used to
  keep a stale thumb forever; dir unchanged (`~/.cache/quickshell-wallpapers`),
  and every finished scan PRUNES `.webp` files no row referenced, so deleting a
  wallpaper also drops its thumb. Thumb size is fixed at 480x270 q80 (`magick`,
  not the `image` crate: that one only encodes WebP LOSSLESS, so parity would
  need libwebp + a C toolchain in CI). Four worker threads — the old loop was
  serial, which is what made a big folder a multi-second stall.
  `wallpapers.scan` is one of the ASYNC ops on the control socket (the other
  family is `mullvad.*`, see that bullet):
  `control::serve` spawns a thread for it and answers `ret\t<id>` when it
  finishes, because the same connection also carries `wallpaper.set` and a
  blocking scan would queue the persist behind it. That is legal only because
  the envelope already carries the caller's id (replies may arrive out of
  order) — do not make another op async without the same id matching.
  `wallpapers.cancel` (sent by `release()` when the picker closes) flips a
  static `AtomicBool` the workers check between files; a cancelled scan answers
  `{"cancelled":true}` and `Wallpapers.scanGen` drops any reply whose scan is no
  longer the current one, so a late answer can never repopulate a closed panel.
  A scan also RESETS the flag at its start, so a cancel from the previous close
  cannot kill the next scan. Env overrides for the fixture test:
  `QSNATIVE_WALLPAPER_DIR`, `QSNATIVE_WALLPAPER_CACHE`.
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
    (and destroys the dropped records) and `notifications.page` returns the
    newest 100 and prunes the rest in the same call. Before this the DB grew
    forever.
  - The panel is keyboard driven (no text field): ↑/↓/Home/End move a
    `selectedIndex`, Enter = `open()` (default action else raise app), Delete =
    remove. Rows show the selection as a primary outline.

- Shape + borders are global: `Settings.roundness` (0..1) multiplies every
  radius through `services/Radii.qml` (`Radii.pill` / `Radii.fixed`), and the
  bar/panel/niri border width comes from the single `Settings.border` with the
  shared `Settings.borderColor` (translucent
  matugen `primary`, see above). PopupBase consumes them as defaults
  (`radius: Radii.fixed(32)`, `contentBorderWidth: Settings.border`,
  `contentBorderColor: Settings.borderColor`) so a derived popup can still
  override its own shape. BarPopup's pill reads `Radii.pill(barHeight)` in BOTH
  states (see the bar bullet for the sticky border).

- RAM budget (measured: 637 MB RSS / 463 MB PSS before the fixes below on
  niri 1920x1080, one window, AMD radeonsi). Breakdown that matters:
  private anon ~381 MB = Qt scene graph + Mesa driver heap (9 QQuickWindows =
  9 GL contexts, one per layer surface; Qt RHI cannot share contexts), shared
  file pages ~178 MB (libLLVM 165 MB mapped, NVIDIA userspace ~150 MB,
  Iosevka TTC 55 MB x5-6). QML JS heap is only ~12 MB — do not "optimise" the
  services for RAM, the cost is graphics.
  Levers that are IN PLACE and must stay:
  - `~/.config/niri/shared.kdl` spawns
    `env __EGL_VENDOR_LIBRARY_FILTER=mesa QSG_NO_DEPTH_BUFFER=1
    QSG_NO_STENCIL_BUFFER=1 qs`. The filter stops glvnd from mapping
    `10_nvidia.json`'s userspace into a shell that renders on the AMD iGPU
    (~150 MB of dead weight); the QSG flags drop the per-surface depth+stencil
    attachment (~8 MB per 1080p surface). The shell clips with scissor
    (rectangular `clip: true`) and shader masks, never stencil.
    `QT_QPA_PLATFORMTHEME` is INTENTIONALLY kept (user needs qt6ct): it maps
    QtWidgets + KF6 icon themes + 34 image plugins, ~20 MB, accepted.
  - Every `Image` must carry `sourceSize` sized to the item. Album art, the
    lock wallpaper and the screenshot freeze were the only ones decoding at
    native resolution (one 3000x3000 cover = 36 MB). Wallpaper decodes at
    exactly one screen, not 1.2x.
  - `PopupBase`'s `RectangularShadow` is `visible: shadowsEnabled &&
    shellOpacity > 0.001`: at opacity 0 it is invisible anyway and Qt frees
    the blurred layer texture instead of holding it for the session.
  Remaining known costs, not bugs: distance-field glyph textures (many Text
  sizes + Nerd Font), Mesa per-context heaps, and the 13 PopupHost panels that
  stay instantiated after their first open (deliberate: state survives close).
- Startup staging (`services/Startup.qml`): the bar + wallpaper come FIRST.
  Anything not needed for the first frames must hang off `Startup.warm`
  (~0.8 s) or `Startup.settled` (~3 s, chained 2.2 s after warm so a slow
  battery cold-build cannot fire it with the first frame), or be loaded on
  demand by its owner — never run unconditionally at boot. Current split:
  - `PopupHost` lazy-loads every panel via `Loader source:` on first open
    (Prevents compiling/instantiating all 13 panels per bar at startup and
    keeps each panel alive afterwards, so state survives closing).
  - `MimeApps` indexes on the settings MIME tab (`ensureIndex()`), not at
    boot. `Launcher` does its index build + usage read at `Startup.warm`
    (`ensureReady()`, idempotent, also re-called on first panel open): the
    store call is BUFFERED by `Store.call` while the daemon socket is still
    down, so it costs the first frames nothing, and the empty-query list is
    already ranked on the very first open instead of sorting itself seconds
    later. `NetworkStatus` probes `nmcli` on first
    network-panel open.
  - Launcher ranking is COUNT first (`launcher.usage` returns `counts` AND
    `last`, both from `launcher_usage`): firefox 12 > telegram 11 > chrome 8,
    and the 11th telegram launch must NOT lift it over firefox. Recency is a
    TIEBREAK only (equal counts → most recent, then name), never the primary
    key — a recency sort moved the just-launched app to the top, which is the
    wrong order and was reverted. `launcher.bump`
    pushes the committed table back as `store\tusage\t<json>` (a `store\t`
    event, not a bare `usage\t` line the client parser drops) and `Launcher`
    registers `Store.on("usage", …)`, so a bump republishes the DB's order
    immediately — the optimistic local increment is only for the frame before
    the push lands.
  - `Notifications` defers its history read to `Startup.warm` (one store
    call; the schema belongs to the store, so a notification arriving before
    that read still persists instead of queueing); the NotificationServer
    still registers at boot.
  - `Osd` backlight detection + `udevadm` wait for `Startup.warm`; the
    screencopy pre-warm waits for `Startup.settled` (heavy GPU capture).
  - Overlay SURFACES are armed on first use, not at boot: `PopupBase` (panel
    host, OSD, taskbar tip, polkit prompt), `ToastHost`, `DismissCatcher` and
    `RegionSelect` map their `PanelWindow` the first time they are needed and
    never unmap it again, so boot maps exactly wallpaper + bar.
  - The `qsnative` daemon (`ensure-daemon`) starts at `Startup.warm`, not at
    boot: it is prep work and its exec/wayland-connect competed with the QML
    build. `Clipboard`/`NightLight` retry their socket every 1.5 s, so they
    simply connect on the first retry.
  - First-frame file reads use `FileView`, not a process fork: colors
    (`matugen.colors`, boot snapshot only — updates are pushed by the daemon),
    settings, wallpaper state, night-light state. The greeter wallpaper
    republish is deferred 3 s.
  - `Displays` rows and `Launcher` usage counts arrive through the same store
    socket as everything else (one call each, no schema statement in QML).
  - QML NEVER runs `sqlite3` and never names a DB file: one named op per
    intent, implemented in `qsnative/src/store.rs`. The `-json` multiple-array
    trap (`PRAGMA busy_timeout` prefixing the SELECT array and silently
    emptying the launcher counts) and the `values`-is-a-keyword trap are now
    unrepresentable — `busy_timeout` is set through the rusqlite API, and the
    schema strings live in exactly one place.
  Rule for new work: if it is only needed when the user opens something, make
  it lazy in that panel/service; if it is preparatory, gate it on a
  `Startup` phase. Do not reintroduce eager panel instances or boot-time
  forks.



