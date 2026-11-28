# Veyra

Veyra is a desktop shell for [niri](https://github.com/YaLTeR/niri) and
[Hyprland](https://hypr.land), built on [Quickshell](https://quickshell.org).

One QML shell renders the entire desktop UI. A Rust backend binary, `veyra`,
does the native work behind it: the detached daemon, Unix sockets, SQLite
storage, compositor config files, clipboard history, night light and more.
Running `veyra` starts the shell.

## Features

**Bar** — workspaces, focused-window taskbar, media, system tray, keyboard
layout, notification bell, bluetooth, network, battery and clock. The bar can
be sticky, floating, or a dynamic island: a centered pill that expands into the
active panel.

**Panels** — application launcher ranked by usage, control center, bluetooth,
network editor (`nmcli`), display configuration, notification history,
clipboard history, wallpaper picker, tray menu, night light, Mullvad VPN,
power mode and per-mode appearance profiles.

**Shell services** — notification daemon with persistence and toast queue,
lock screen, PolicyKit agent, OSD for volume/brightness, screenshots
(area/full/monitor), wallpaper handling with `matugen` palette, live appearance
settings, and per-compositor look synchronization.

**Native backend** (`veyra`) — one detached daemon per shell process providing:

- settings + store control socket (atomic `settings.json` writes, profiles,
  display rows, look/MIME/wallpaper/Mullvad operations),
- clipboard history over `ext_data_control`, stored in SQLite,
- night light via Hyprland CTM or `wlr-gamma-control`,
- keyboard-layout tracking,
- desktop-entry index and launcher ranking,
- wallpaper scanning and thumbnails.

## Requirements

- A Wayland session on **niri** or **Hyprland**.
  The session is detected from `NIRI_SOCKET`; anything else takes the
  Hyprland path.
- **Quickshell 0.3.2+** (`qs` / `quickshell` on `PATH`) and Qt 6.
- **Rust** (stable) only when building from source. Prebuilt releases need
  nothing but the download.

Optional integrations, picked up when present:

| Tool | Used for |
| --- | --- |
| `matugen` | regenerating the palette from the selected wallpaper |
| ImageMagick (`magick`) | wallpaper thumbnails |
| NetworkManager (`nmcli`) | network editor |
| Mullvad CLI (`mullvad`) | VPN panel |
| `kitty` | terminal opacity sync |
| `hyprctl` / `niri` | compositor look + display control |
| power-profiles-daemon | power mode switch |
| Nerd Font | icons (defaults: Iosevka / Iosevka Fixed / IosevkaTerm Nerd Font) |

## Installation

Quickshell resolves this project as its **default configuration** at
`~/.config/quickshell/shell.qml`, and `qs ipc` (used by key bindings) uses the
same path. Keep the checkout there:

```sh
git clone https://github.com/xucenh/veyra.git ~/.config/quickshell
cd ~/.config/quickshell
./install.sh                # download the release binary
```

`install.sh` installs `veyra` into `~/.local/bin` and links it to
`veyra/target/release/veyra`, the path the QML side execs.

Build from source instead:

```sh
./install.sh --from-source                      # cargo build + link into ~/.local/bin
# or, manually:
cargo build --release --manifest-path veyra/Cargo.toml
```

Other options: `./install.sh --bin-dir DIR` and `./install.sh --repo owner/name`
(the repo slug defaults to `origin`).

If the checkout cannot live at `~/.config/quickshell`, point the launcher at it
with `VEYRA_SHELL_DIR=/path/to/checkout`.

## Running

```sh
veyra             # start the shell in the foreground
veyra -d          # start detached from the terminal (same as `qs -d`)
veyra --help      # launcher + internal modes
```

The launcher locates the QML root (`VEYRA_SHELL_DIR` → its own checkout → XDG
config dirs) and execs:

```sh
quickshell -p ~/.config/quickshell \
  --log-rules quickshell.service.sni.watcher.warning=false
```

Because the config path is unchanged, IPC keeps working as before:

```sh
qs ipc call panel toggle launcher
```

Start it from the compositor:

```kdl
# niri (shared.kdl)
spawn-sh-at-startup "env __EGL_VENDOR_LIBRARY_FILTER=mesa QSG_NO_DEPTH_BUFFER=1 QSG_NO_STENCIL_BUFFER=1 veyra"
```

```lua
-- Hyprland (autostart.lua)
hl.on("hyprland.start", function ()
  hl.exec_cmd("veyra")
end)
```

## Architecture

```mermaid
flowchart LR
  QML["QML shell<br/>shell.qml · components/ · services/"]
  CLI["veyra one-shot modes"]
  D["veyra daemon<br/>detached, one per shell"]
  S[("$XDG_RUNTIME_DIR/veyra-PID/*.sock")]
  QML --> CLI
  QML <--> S
  CLI --> D
  D <--> S
```

- **QML** (`shell.qml`, `components/`, `services/`) owns rendering, state
  singletons and IPC handlers. Panels and windows are lazy: they load on first
  use and are destroyed when closed.
- **`veyra` daemon** is spawned once per shell (`veyra ensure-daemon <pid>`)
  and runs every subsystem as a thread in one process: control socket,
  clipboard, nightlight, keyboard layout, desktop index. It exits when the
  shell process disappears.
- **Sockets** live in a per-shell runtime dir, so two Quickshell instances
  never share state or fight over a socket.
- **Startup staging** (`Startup.warm` / `Startup.settled`) keeps expensive work
  out of the first frames; everything user-triggered loads on demand.
- **Session backend** compiles exactly one compositor module (niri or
  Hyprland) via a `Loader` with a string URL.

## Files

| Path | Contents |
| --- | --- |
| `~/.config/quickshell/settings.json` | appearance and shell settings (owned by `veyra`) |
| `~/.config/quickshell/wallpaper.state` | selected wallpaper |
| `~/.config/quickshell/nightlight.state` | night-light temperature |
| `~/.config/quickshell/matugen.colors` | current palette |
| `~/.config/quickshell/quickshell.db` | profiles, profile selection, display rows |
| `~/.config/quickshell/notifications.db` | notification history, clipboard history, launcher usage |
| `$XDG_CACHE_HOME/quickshell/clipboard` | cached clipboard images |
| `$XDG_RUNTIME_DIR/veyra-<pid>/` | daemon sockets and lock |
| `~/Pictures/Wallpaper` | wallpaper source scanned by the picker |

## Project layout

```
shell.qml              shell root: bar, lock, overlays, IPC
components/            UI by feature (Bar, Island, Launcher, Settings, …)
services/              state singletons and socket clients
veyra/                 Rust backend (crate + binary `veyra`)
greetd/                optional greetd session (separate minimal shell)
icons/                 SVG icon sets
install.sh             binary install/link script
patches/               Quickshell patch used by the niri backend
```

## Notes

- `patches/qml-niri-windowmodel-get.patch` adds `WindowModel::get(int)` to
  Quickshell's niri module, used by the niri session backend.
- `greetd/` is an independent greeter configuration; it is not started by
  `veyra`.
- Build the backend after Rust changes with
  `cargo build --release --manifest-path veyra/Cargo.toml`.
