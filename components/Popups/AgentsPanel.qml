import QtQuick
import qs.services
import qs.components.Lists
import qs.components.Networking

// Agents panel: a two-step browser for both agents' session stores.
//
// Opening shows the AGENT LIST first (hermes / omp). Selecting one drills into
// that agent's sessions; Esc/left/back returns to the agent list, and Esc there
// closes the panel. The panel is a front end only: rows come from veyra
// (`agents.hermes.list` / `agents.omp.list`), and every action is a `Store.rpc`
// call. No SQL, no file scanning, no shell strings in QML. There is no chat:
// Hermes' interactive session is opened in a terminal, where its own TUI (and
// its tools) run.
//
// Opening a terminal CLOSES the panel first: the popup/island owns a keyboard
// grab, and a kitty that cannot take focus is useless. Delete is two-step
// (d then y/Enter, or the row's × then "delete"); the inline form makes a new
// session in one place instead of sending the user to a terminal to type a
// command.
//
// Keyboard: Esc closes / steps back, j/k move, enter (or l/right) enters,
// h/left steps back, d deletes, n creates, r refreshes.
//
// Memory: the panel is inactive whenever the host hides it. `Agents.release()`
// then drops both session arrays and the error; the view resets to the agent
// list, so the next open starts at the top. Row delegates are destroyed on
// close by nulling the list models.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    readonly property int padding: 16
    readonly property int gap: 12
    readonly property int rowH: Math.round(barHeight * 1.22)
    readonly property int topBarHeight: Math.round(barHeight * 1.05)
    readonly property int headerHeight: Math.round(barHeight * 0.82)

    // "agents" = the drill-down root, "sessions" = one agent's sessions.
    property string view: "agents"
    property int agentIndex: 0
    property string section: "hermes"
    property int hermesIndex: 0
    property int ompIndex: 0
    property bool newForm: false
    property string newCwd: ""
    property string newTitle: ""
    property var pendingDelete: null
    // The "new <agent> session" row is the first item of the session list, so
    // selection is a position in that combined list: 0 = the new row, i+1 =
    // session i. `newSelected` is that position-0 state; the per-agent indices
    // stay session indices (0-based, without the new row).
    property bool newSelected: false

    readonly property var sessionRows: {
        const rows = root.rowsFor(root.section);
        return [{ __new: true, title: "+ new" }].concat(rows);
    }

    onViewChanged: root.syncListSelection()
    onAgentIndexChanged: root.syncListSelection()
    onSectionChanged: root.syncListSelection()
    onHermesIndexChanged: root.syncListSelection()
    onOmpIndexChanged: root.syncListSelection()
    onNewSelectedChanged: root.syncListSelection()

    // PillList's own currentIndex is set from here instead of a declarative
    // binding: a model change inside ListView can write currentIndex itself,
    // which is exactly how the picker's pill ended up on row 0 while
    // `agentIndex` still pointed at the opened agent.
    function syncListSelection() {
        if (agentList)
            // Keep the picker's selection while its page is hidden. Resetting
            // it to -1 parks the pill at y=0, and coming back made it animate
            // down from the first row; an unchanged index appears in place.
            agentList.currentIndex = root.agentIndex;
        if (sessionList)
            sessionList.currentIndex = root.view === "sessions"
                ? (root.newSelected ? 0 : root.indexFor(root.section) + 1) : -1;
    }

    // The drill-down root rows. Counts come from the lists the same refresh
    // already loads, so the picker is populated before it is entered.
    readonly property var agentRows: [
        { id: "hermes", title: "hermes", detail: Agents.hermesSessions.length + " sessions" },
        { id: "omp", title: "omp", detail: Agents.ompSessions.length + " sessions" }
    ]

    // The island host centers the shell with NO edge clamp and clips it, so a
    // fixed width overflows any output narrower than that. The agent chooser is
    // a compact two-row menu and takes HALF the width; the session list keeps
    // the full width because a row carries a title, model/project, age, count
    // and cost. The host is a PanelWindow (bar popup host) or IslandSurface;
    // both expose `.screen`, so the same clamp works in both modes.
    readonly property var hostScreen: root.host && root.host.screen ? root.host.screen : null
    readonly property real maxContentWidth: root.hostScreen
        ? Math.min(720, Math.max(520, root.hostScreen.width - 48)) : 720
    // Halve only the picker; the session browser never changes width.
    property real contentWidth: root.view === "agents"
        ? Math.round(root.maxContentWidth / 2) : root.maxContentWidth

    readonly property real maxContentHeight: root.hostScreen
        ? Math.min(620, Math.max(320, root.hostScreen.height - 96)) : 620
    // The two-row chooser needs no more than its own rows.
    readonly property real agentListHeight: Math.round(root.rowH * 2 + 14)
    // n rows + (n-1) 2px gaps + the list's 6px margins top/bottom.
    readonly property real sessionListHeight: {
        const n = root.sessionRows.length;
        return Math.max(0, n * root.rowH + Math.max(0, n - 1) * 2 + 12);
    }
    // The inline form / delete confirm pushes the list down while visible.
    readonly property real formExtra: (root.newForm || root.pendingDelete !== null)
        ? root.topBarHeight + 8 : 0
    // Dynamic like the other popups: the shell grows to the content and stops
    // at the screen cap, so the picker (two rows) is a short panel and a long
    // session list scrolls instead of leaving empty space below.
    property real contentHeight: {
        const chrome = root.padding * 2 + root.headerHeight + root.gap;
        const list = root.view === "agents"
            ? root.agentListHeight : root.formExtra + root.sessionListHeight;
        return Math.min(root.maxContentHeight, chrome + list);
    }

    function focusFirst() {
        if (root.newForm)
            newCwdField.forceActiveFocus();
        else
            keys.forceActiveFocus();
    }

    onActiveChanged: {
        Agents.active = root.active;
        if (root.active) {
            // Every open starts at the agent list, even when the non-island
            // host kept this item alive from a previous session drill-down.
            root.view = "agents";
            root.agentIndex = 0;
            root.newSelected = false;
            root.syncListSelection();
            Agents.refresh();
            Qt.callLater(root.focusFirst);
        } else {
            Agents.release();
            root.pendingDelete = null;
            root.newForm = false;
            root.view = "agents";
        }
    }

    Component.onCompleted: root.syncListSelection()

    Connections {
        target: Agents
        function onHermesSessionsChanged() {
            root.clampIndexes();
        }
        function onOmpSessionsChanged() {
            root.clampIndexes();
        }
    }

    function clampIndexes() {
        const h = Agents.hermesSessions.length;
        const o = Agents.ompSessions.length;
        root.hermesIndex = h === 0 ? 0 : Math.min(root.hermesIndex, h - 1);
        root.ompIndex = o === 0 ? 0 : Math.min(root.ompIndex, o - 1);
        if (root.rowsFor(root.section).length === 0)
            root.newSelected = true;
        // The model just rebuilt; re-apply the list's selection after the view
        // has rebuilt itself (ListView may reset currentIndex on model change).
        Qt.callLater(root.syncListSelection);
    }

    function selectedAgent() {
        const rows = root.agentRows;
        return root.agentIndex >= 0 && root.agentIndex < rows.length ? rows[root.agentIndex] : null;
    }

    function moveAgent(delta) {
        const rows = root.agentRows;
        if (rows.length === 0)
            return;
        root.agentIndex = Math.max(0, Math.min(rows.length - 1, root.agentIndex + delta));
    }

    function enterAgent() {
        const agent = root.selectedAgent();
        if (!agent)
            return;
        root.openAgent(agent.id);
    }

    function openAgent(kind) {
        root.section = kind;
        root.newForm = false;
        root.pendingDelete = null;
        // The list opens on the "+ new" row; the sessions are one step below.
        root.newSelected = true;
        const rows = root.rowsFor(kind);
        if (rows.length > 0)
            root.setIndex(kind, Math.max(0, Math.min(root.indexFor(kind), rows.length - 1)));
        root.view = "sessions";
        Qt.callLater(() => {
            root.syncListSelection();
            keys.forceActiveFocus();
        });
    }

    function backToAgents() {
        root.newForm = false;
        root.pendingDelete = null;
        root.view = "agents";
        Qt.callLater(() => {
            root.syncListSelection();
            keys.forceActiveFocus();
        });
    }

    function rowsFor(kind) {
        return kind === "hermes" ? Agents.hermesSessions : Agents.ompSessions;
    }

    function indexFor(kind) {
        return kind === "hermes" ? root.hermesIndex : root.ompIndex;
    }

    function setIndex(kind, index) {
        if (kind === "hermes")
            root.hermesIndex = index;
        else
            root.ompIndex = index;
    }

    function selectedRow() {
        if (root.newSelected)
            return null;
        const rows = root.rowsFor(root.section);
        const index = root.indexFor(root.section);
        return index >= 0 && index < rows.length ? rows[index] : null;
    }

    function moveSession(delta) {
        const rows = root.rowsFor(root.section);
        const pos = root.newSelected ? 0 : root.indexFor(root.section) + 1;
        const next = Math.max(0, Math.min(rows.length, pos + delta));
        if (next === 0) {
            root.newSelected = true;
        } else {
            root.newSelected = false;
            root.setIndex(root.section, next - 1);
        }
    }

    function activateSession() {
        if (root.newSelected)
            root.openNewForm();
        else
            root.openSelected();
    }

    function openRow(row, kind) {
        if (!row)
            return;
        // Close first: the host holds the keyboard grab and a terminal behind
        // a grab never receives the keystrokes the user is about to type.
        root.host.close();
        if (kind === "hermes")
            Agents.openHermes(row.id);
        else
            Agents.openOmp(row.id, row.cwd);
    }

    function openSelected() {
        root.openRow(root.selectedRow(), root.section);
    }

    function requestDelete(row, kind) {
        if (!row)
            return;
        root.pendingDelete = {
            kind: kind,
            id: row.id || "",
            path: row.path || "",
            title: row.title || ""
        };
    }

    function deleteSelected() {
        if (root.newSelected)
            return;
        root.requestDelete(root.selectedRow(), root.section);
    }

    function confirmDelete() {
        const pending = root.pendingDelete;
        root.pendingDelete = null;
        if (!pending)
            return;
        if (pending.kind === "hermes")
            Agents.deleteHermes(pending.id);
        else
            Agents.deleteOmp(pending.path);
    }

    function openNewForm() {
        root.newCwd = Agents.lastCwd;
        root.newTitle = "";
        root.newForm = true;
        newCwdField.text = root.newCwd;
        newTitleField.text = "";
        Qt.callLater(() => newCwdField.forceActiveFocus());
    }

    function submitNew() {
        const cwd = root.newCwd.trim();
        if (cwd === "")
            return;
        const title = root.section === "hermes" ? root.newTitle.trim() : "";
        root.newForm = false;
        root.host.close();
        if (root.section === "hermes")
            Agents.newHermes(cwd, title);
        else
            Agents.newOmp(cwd);
    }

    function handleFormKey(event) {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.submitNew();
            event.accepted = true;
            return;
        }
        root.handleKey(event);
    }

    function handleKey(event) {
        if (event.key === Qt.Key_Escape) {
            if (root.pendingDelete !== null) {
                root.pendingDelete = null;
            } else if (root.newForm) {
                root.newForm = false;
                Qt.callLater(() => keys.forceActiveFocus());
            } else if (root.view === "sessions") {
                root.backToAgents();
            } else {
                root.host.dismiss();
            }
            event.accepted = true;
            return;
        }

        // The delete confirm is modal so a stray key can never fire another
        // action behind it.
        if (root.pendingDelete !== null) {
            const key = String(event.text || "").toLowerCase();
            if (key === "y" || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                root.confirmDelete();
            else if (key === "n")
                root.pendingDelete = null;
            event.accepted = true;
            return;
        }
        if (root.newForm)
            return;
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
            return;

        const key = event.key;
        const text = String(event.text || "").toLowerCase();

        if (root.view === "agents") {
            if (key === Qt.Key_J || key === Qt.Key_Down) {
                root.moveAgent(1);
            } else if (key === Qt.Key_K || key === Qt.Key_Up) {
                root.moveAgent(-1);
            } else if (key === Qt.Key_Return || key === Qt.Key_Enter
                    || key === Qt.Key_L || key === Qt.Key_Right) {
                root.enterAgent();
            } else if (text === "r") {
                Agents.refresh();
            } else {
                return;
            }
            event.accepted = true;
            return;
        }

        if (key === Qt.Key_J || key === Qt.Key_Down) {
            root.moveSession(1);
        } else if (key === Qt.Key_K || key === Qt.Key_Up) {
            root.moveSession(-1);
        } else if (key === Qt.Key_H || key === Qt.Key_Left) {
            root.backToAgents();
        } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
            root.activateSession();
        } else if (text === "d") {
            root.deleteSelected();
        } else if (text === "n") {
            root.openNewForm();
        } else if (text === "r") {
            Agents.refresh();
        } else {
            return;
        }
        event.accepted = true;
    }

    // Focus holder: no text field, so every key (j/k, enter, esc) lands here.
    Item {
        id: keys
        width: parent.width
        height: 0
        focus: root.active && !root.newForm
        Keys.onPressed: event => root.handleKey(event)
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap

        Row {
            id: headerRow
            width: layout.width
            height: root.headerHeight
            spacing: 8

            BackButton {
                barHeight: root.barHeight
                visible: root.view === "sessions"
                anchors.verticalCenter: parent.verticalCenter
                onActivated: root.backToAgents()
            }

            Text {
                height: Math.round(root.barHeight * 0.82)
                verticalAlignment: Text.AlignVCenter
                text: root.view === "agents"
                    ? "agents"
                    : root.section + " sessions · " + root.rowsFor(root.section).length
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)
                font.bold: true
            }

            Spinner {
                barHeight: root.barHeight
                tint: Colors.tertiary
                visible: Agents.loading
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                width: Math.max(0, Math.min(240,
                    root.contentWidth - (root.view === "sessions" ? 300 : 160)))
                height: Math.round(root.barHeight * 0.82)
                verticalAlignment: Text.AlignVCenter
                visible: Agents.error !== ""
                text: Agents.error
                color: Colors.error
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                elide: Text.ElideRight
            }
        }

        Item {
            id: body
            width: layout.width
            height: Math.max(0, root.contentHeight - root.padding * 2 - root.headerHeight - root.gap)

            // ── Agent picker (first view) ───────────────────────────────
            Item {
                id: agentsPage
                anchors.fill: parent
                visible: root.view === "agents"

                Item {
                    id: agentListBox
                    width: parent.width
                    height: root.agentListHeight
                    clip: true

                    PillList {
                        id: agentList
                        anchors.fill: parent
                        anchors.margins: 6
                        rowH: root.rowH
                        filtering: false
                        // Model stays live while the panel is active (not
                        // gated by `view`): swapping it to null on drill-in
                        // is what let ListView reset its own currentIndex.
                        model: root.active ? root.agentRows : null

                        delegate: AgentChoiceRow {
                            required property var modelData
                            required property int index

                            width: agentList.width
                            height: agentList.rowH
                            barHeight: root.barHeight
                            title: modelData.title
                            detail: modelData.detail
                            selected: index === root.agentIndex

                            onActivated: {
                                root.agentIndex = index;
                                root.openAgent(modelData.id);
                            }
                            onHoverChanged: over => {
                                if (over)
                                    agentList.hoverIndex = index;
                                else if (agentList.hoverIndex === index)
                                    agentList.hoverIndex = -1;
                            }
                        }
                    }
                }
            }

            // ── One agent's sessions (drilled-in view) ──────────────────
            Item {
                id: sessionsPage
                anchors.fill: parent
                visible: root.view === "sessions"

                Item {
                    id: topBar
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: root.topBarHeight
                    visible: root.newForm || root.pendingDelete !== null

                    Row {
                        id: newRow
                        anchors.fill: parent
                        spacing: 8
                        visible: root.newForm

                        Text {
                            height: parent.height
                            verticalAlignment: Text.AlignVCenter
                            text: "new " + root.section
                            color: Colors.on_surface
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                        }

                        AgentField {
                            id: newCwdField
                            // Grows with the panel; the 720px list leaves this
                            // at ~240px, enough for a project path.
                            width: Math.max(140, root.contentWidth - 480)
                            height: Math.round(root.barHeight * 0.95)
                            barHeight: root.barHeight
                            placeholder: "working directory"
                            active: root.newForm
                            onEdited: value => root.newCwd = value
                            onKeyPressed: event => root.handleFormKey(event)
                        }

                        AgentField {
                            id: newTitleField
                            width: Math.round(root.barHeight * 4)
                            height: Math.round(root.barHeight * 0.95)
                            // Optional field: on a very narrow clamped panel it
                            // would push the row past the edge, so it only
                            // appears when there is room for it.
                            visible: root.section === "hermes" && root.contentWidth >= 640
                            barHeight: root.barHeight
                            placeholder: "title (optional)"
                            active: root.newForm
                            onEdited: value => root.newTitle = value
                            onKeyPressed: event => root.handleFormKey(event)
                        }

                        ActionButton {
                            barHeight: root.barHeight
                            label: "create"
                            accent: true
                            onActivated: root.submitNew()
                        }

                        ActionButton {
                            barHeight: root.barHeight
                            label: "cancel"
                            onActivated: {
                                root.newForm = false;
                                keys.forceActiveFocus();
                            }
                        }
                    }

                    Row {
                        id: deleteRow
                        anchors.fill: parent
                        spacing: 8
                        visible: root.pendingDelete !== null

                        Text {
                            width: Math.max(200, parent.width - 260)
                            height: parent.height
                            verticalAlignment: Text.AlignVCenter
                            text: root.pendingDelete
                                ? "delete \u201c" + root.pendingDelete.title + "\u201d permanently?"
                                : ""
                            color: Colors.on_surface
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                            elide: Text.ElideRight
                        }

                        ActionButton {
                            barHeight: root.barHeight
                            label: "delete"
                            danger: true
                            onActivated: root.confirmDelete()
                        }

                        ActionButton {
                            barHeight: root.barHeight
                            label: "cancel (n)"
                            onActivated: {
                                root.pendingDelete = null;
                                keys.forceActiveFocus();
                            }
                        }
                    }
                }

                Item {
                    anchors.top: topBar.visible ? topBar.bottom : parent.top
                    anchors.topMargin: topBar.visible ? 8 : 0
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    clip: true

                    PillList {
                        id: sessionList
                        anchors.fill: parent
                        anchors.margins: 6
                        rowH: root.rowH
                        filtering: false
                        model: root.active && root.view === "sessions" ? root.sessionRows : null

                        delegate: AgentSessionRow {
                            required property var modelData
                            required property int index

                            readonly property bool isNew: modelData.__new === true

                            width: sessionList.width
                            height: sessionList.rowH
                            barHeight: root.barHeight
                            title: modelData.title
                            chip: isNew ? "" : root.section === "hermes" ? (modelData.source || "") : ""
                            detail: isNew ? "" : root.section === "hermes"
                                ? (modelData.model || "")
                                : (modelData.project || "")
                            age: isNew ? "" : Agents.age(root.section === "hermes"
                                ? modelData.started_at : modelData.mtime)
                            meta: isNew ? "" : root.section === "hermes"
                                ? root.hermesMeta(modelData)
                                : Agents.bytes(modelData.size)
                            deletable: !isNew
                            selected: root.view === "sessions" && (isNew
                                ? root.newSelected
                                : !root.newSelected && index === root.indexFor(root.section) + 1)

                            onActivated: {
                                if (isNew) {
                                    root.newSelected = true;
                                    root.openNewForm();
                                } else {
                                    root.newSelected = false;
                                    root.setIndex(root.section, index - 1);
                                    root.openRow(modelData, root.section);
                                }
                            }
                            onDeleteRequested: {
                                if (isNew)
                                    return;
                                root.newSelected = false;
                                root.setIndex(root.section, index - 1);
                                root.requestDelete(modelData, root.section);
                            }
                            onHoverChanged: over => {
                                if (over)
                                    sessionList.hoverIndex = index;
                                else if (sessionList.hoverIndex === index)
                                    sessionList.hoverIndex = -1;
                            }
                        }
                    }
                }
            }
        }
    }

    function hermesMeta(row) {
        let out = (row.message_count || 0) + " msg";
        const cost = Agents.cost(row.cost);
        if (cost !== "")
            out += " · " + cost;
        if (row.pinned)
            out += " · pinned";
        if (row.archived)
            out += " · archived";
        return out;
    }
}
