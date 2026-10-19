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
   chip and control is fully rounded (`radius: height / 2` for pills/rows,
   `radius: height/2` or full circle for square items) unless a shape is
   explicitly required otherwise (e.g. popup panels, thumbnails, tracks). No
   square corners on interactive controls. Follow Material colour roles
   (`primary`/`on_primary`, `surface_container*`, `outline*`) and Material
   state layers (hover tint, selection = `primary` bg + `on_primary` text),
   elevation/transparent-frame spacing. This rule applies to all current and
   future components.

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
- Memory reality check (measured, niri 1920x1080, 1 window): ~660 MB RSS with
  only `libNiri` loaded; forcing the inactive-path (`Niri` backends removed)
  changes nothing measurable; `QT_QUICK_BACKEND=software` drops it to ~370 MB.
  The RAM is QtQuick scene + NVIDIA GL + bar UI, NOT the compositor
  integrations — do not "fix" compositor loading for RAM numbers.
- Colors source of truth = `matugen.colors`, regenerated by matugen.
- Colors singleton in QML, updated over IPC, drives entire UI theme.
- `qsnative` = persistent Rust helper (`watch`) + one-shot modes (`read`, `send`).
- niri popup invariant: while a `PopupBase` surface is open its
  `WlrLayershell.keyboardFocus` must not change, even when a child menu is up
  (`suspendGrab` only suspends the Hyprland grab). niri ungrabs ALL popups of a
  surface on any keyboard-focus change, so a menu died ms after opening when
  the focus dropped to `None`. Keep niri focus gated on `niriKeyboardHeld`, not
  on `grabbing`.


