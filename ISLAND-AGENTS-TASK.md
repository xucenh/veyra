# TASK: Open the Agents panel inside the dynamic island

## The bug the user reported

In island mode (`settings.json` currently has `"dynamicIslandMode": true`) the
control center opens **inside the dynamic island** — it grows out of the resting
pill. The Agents panel (`components/Popups/AgentsPanel.qml`) does **not**: it
opens in the bar's shared popup host below the bar instead, which looks like a
different, older UI.

Expected: when `Settings.dynamicIslandMode` is true, `Super+A` / `Super+Shift+A`
must open the Agents panel **inside the island**, exactly like `Super+S` opens
the control center.

## Root cause (verified, do not re-derive from scratch)

`components/Bar/Bar.qml` already does mode-aware routing:

```qml
function openHostPanel(name, x) {
    if (Settings.dynamicIslandMode && IslandPanels.has(name)) {
        popupHost.close();
        islandSurface.openPanel(name);
        return;
    }
    islandSurface.close();
    popupHost.openPanel(name, x);
}
// toggleHostPanel() mirrors this for bar-widget clicks
```

`components/Island/IslandSurface.qml` builds one lazy `Loader` per row of
`services/IslandPanels.qml` (`Repeater { model: IslandPanels.items }`) and sizes
each item to the size the *panel* reports.

So the ONLY thing missing is the registry row:

`services/IslandPanels.qml` lists launcher, clipboard, media, network,
bluetooth, tray, calendar, wallpapers, notifications, power, **controlcenter**,
nightlight, display — and no `agents`.

## Required change 1 — register the panel (the actual fix)

In `services/IslandPanels.qml`, add to `items`:

```qml
{ id: "agents", name: "agents", file: "../Popups/AgentsPanel.qml" }
```

Constraints on that row:
- `id` MUST be exactly `"agents"`. It is matched against `Panels.current` and the
  IPC name `qs ipc call panel toggle agents`, and against `Panels.requestTab`.
- `file` is resolved relative to `components/Island/`, hence `"../Popups/…"`.
- Keep the existing alphabetical-ish grouping; do not reorder existing rows.
- Do NOT remove or change the `agents` entry in `components/Popups/PopupHost.qml`
  (`agentsLoader`, the `loaderFor()` case, the `contentItems()` entry). The panel
  must keep working when island mode is OFF, which still uses that host.

## Required change 2 — `AgentsPanel.qml` must satisfy the island content contract

`components/Island/IslandSurface.qml` documents the contract at the top of the
file. `AgentsPanel.qml` already declares all of it — **verify, do not assume**:

| contract        | present in AgentsPanel? | note |
|-----------------|------------------------|------|
| `host`          | yes (`property var host: null`) | island calls `item.host = root` on load |
| `barHeight`     | yes | island pushes `root.barHeight` |
| `active`        | yes | island sets `true` on open, `false` when the close settles |
| `contentWidth`  | yes (`1040`) | island sizes the shell to it |
| `contentHeight` | yes (`620`)  | island sizes the shell to it |
| `focusFirst()`  | yes | island calls it via `Qt.callLater` |
| `host.close()`  | used at lines ~176, ~228 (open terminal / create session) | `IslandSurface.close()` exists |
| `host.dismiss()`| used at ~271 (Esc) | `IslandSurface.dismiss()` exists |

Fix anything that turns out not to hold.

## Required change 3 — make the panel size screen-aware

`AgentsPanel` reports a fixed 1040×620. The island shell grows to whatever the
panel reports and centers it (`x = (parent.width - width) / 2`) with **no clamp**,
so on a narrower output than the current 1920px eDP-1 it would overflow the
screen edge and be clipped by the layer surface.

Clamp both dimensions against the host's screen when one is available, and keep
the current values as the fallback when it is not:

```qml
readonly property var hostScreen: root.host && root.host.screen ? root.host.screen : null
property real contentWidth: root.hostScreen
    ? Math.min(1040, Math.max(520, root.hostScreen.width - 48)) : 1040
property real contentHeight: root.hostScreen
    ? Math.min(620, Math.max(320, root.hostScreen.height - 96)) : 620
```

Keep the panel's own internal layout fluid if it hard-codes any width from
1040/620 — grep for those numbers in `AgentsPanel.qml`, `AgentTab.qml`,
`AgentSessionRow.qml`, `AgentMessage.qml`, `AgentField.qml` and make the ones
that matter derive from `contentWidth`/`contentHeight` instead of the literals.
Do not restyle the panel; this is only about not overflowing.

Note: `IslandSurface` already eases the shell to `contentWidth`/`contentHeight`
through `onContentWidthChanged` / `onContentHeightChanged`, so no animation work
is needed.

## Required change 4 — preselect the tab before the panel is created

`shell.qml`'s `IpcHandler` currently does:

```qml
function toggleTab(name: string, tab: string): void {
    Panels.toggle(name);        // this creates the panel
    Panels.requestTab(name, tab); // tab set after creation
}
```

The panel survives this today only because it reads the `Agents.tab` singleton
reactively. Set the tab FIRST so the panel is created already on the right tab
(no visible flash through the chat tab when `toggleTab agents sessions` runs):

```qml
function toggleTab(name: string, tab: string): void {
    Panels.requestTab(name, tab);
    Panels.toggle(name);
}
```

Keep both function names exactly as they are — QML forbids duplicate method
names, so `toggle(name)` and `toggleTab(name, tab)` must stay two methods.

## Required change 5 — confirm lifecycle/memory still holds

The project rule is that a closed panel's contents leave RAM.

- `IslandSurface.closeTimer` sets `item.active = false` and then
  `root.loadedNames = []`, which deactivates and destroys every island panel
  item. `AgentsPanel.onActiveChanged` answers `active === false` with
  `Agents.release()` (drops both session arrays, stops the status poll, clears
  the error). Confirm that path still runs under the island and that nothing in
  `AgentsPanel` relies on `PopupHost`-only teardown (PopupHost merely nulls the
  item the same way).
- Confirm the chat transcript is still owned by the `AgentChat` singleton (capped
  at `maxEntries: 200`), so closing the island drops the panel item but not the
  conversation.

## Do NOT

- Do not run `qs` or `quickshell` to test QML. `AGENTS.md` forbids it; a human
  tests the shell and reports errors. `qmllint` / parse-level checks only.
- Do not change any model configuration (`~/.omp/agent/config.yml`, `--model`,
  `--smol`, `--slow`, `--plan`).
- Do not touch `veyra/` — this is a QML-only change, so skip `cargo build`.
- Do not add `agents` as a bar widget, and do not delete the PopupHost
  registration (non-island mode must keep working).
- Do not widen or restyle other panels.

## Definition of done

1. `services/IslandPanels.qml` contains the `agents` row with `id: "agents"`.
2. `AgentsPanel.qml` sizes itself from the host screen, clamped, with 1040×620
   as the fallback.
3. `shell.qml`'s `toggleTab` sets the tab before toggling.
4. `qmllint` (or the project's parse check) is clean on every file you touched.
5. `git diff` shows only: `services/IslandPanels.qml`, `components/Popups/AgentsPanel.qml`,
   `shell.qml`, and any of the four `Agent*.qml` children you had to de-hardcode.
6. You report, per file, what you changed and which contract item you verified —
   not a claim that the UI works, since you cannot run it.
