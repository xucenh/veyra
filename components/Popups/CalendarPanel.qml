import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components.Networking
import qs.components.Calendar

// Host content inside PopupHost (not a window): stateless, no activation
// hooks; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    function focusFirst() {
    }

    readonly property int padding: 16
    readonly property int gap: 8
    // Same panel width as every other popup (network is the reference);
    // the 7-column grid takes exactly the leftover width.
    property real contentWidth: 360
    readonly property int cellGap: 2
    readonly property real cellSize: (root.contentWidth - root.padding * 2 - root.cellGap * 6) / 7

    property date viewDate: {
        const n = clock.date;
        return new Date(n.getFullYear(), n.getMonth(), 1);
    }
    property date selectedDate: new Date()

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    readonly property var gridDays: {
        const ref = root.viewDate;
        const y = ref.getFullYear();
        const m = ref.getMonth();
        const lead = (new Date(y, m, 1).getDay() + 6) % 7;
        const daysInMonth = new Date(y, m + 1, 0).getDate();
        const total = Math.ceil((lead + daysInMonth) / 7) * 7;
        const cells = [];
        for (let i = 0; i < total; i++) {
            const d = new Date(y, m, i - lead + 1);
            cells.push({
                day: d.getDate(),
                inMonth: d.getMonth() === m,
                date: d
            });
        }
        return cells;
    }

    readonly property var weekdayNames: {
        const names = [];
        for (let i = 0; i < 7; i++)
            names.push(Qt.locale().dayName(i + 1, Locale.ShortFormat));
        return names;
    }

    property real contentHeight: layout.implicitHeight + padding * 2

    function prevMonth() {
        viewDate = new Date(viewDate.getFullYear(), viewDate.getMonth() - 1, 1);
    }

    function nextMonth() {
        viewDate = new Date(viewDate.getFullYear(), viewDate.getMonth() + 1, 1);
    }

    function goToday() {
        const n = clock.date;
        viewDate = new Date(n.getFullYear(), n.getMonth(), 1);
        selectedDate = new Date(n.getFullYear(), n.getMonth(), n.getDate());
    }

    function sameDay(a, b) {
        return a.getFullYear() === b.getFullYear()
            && a.getMonth() === b.getMonth()
            && a.getDate() === b.getDate();
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        // Focus holder (no input field here): gives the window a focus target
        // so Esc reaches us and closes the host.
        Item {
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.dismiss()
        }

        RowLayout {
            width: layout.width
            spacing: 4

            IconButton {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                glyph: "\u{f0141}"
                onActivated: root.prevMonth()
            }

            Text {
                id: title
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                text: Qt.formatDate(root.viewDate, "MMMM yyyy")
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)
                font.bold: true

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.goToday()
                }
            }

            IconButton {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                glyph: "\u{f0142}"
                onActivated: root.nextMonth()
            }
        }

        Row {
            width: layout.width
            spacing: root.cellGap

            Repeater {
                model: root.weekdayNames

                delegate: Item {
                    required property string modelData
                    width: root.cellSize
                    height: Math.round(root.barHeight * 0.42)

                    Text {
                        anchors.centerIn: parent
                        text: modelData
          color: Colors.on_surface_variant
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                        font.bold: true
                    }
                }
            }
        }

        Grid {
            width: layout.width
            columns: 7
            rowSpacing: root.cellGap
            columnSpacing: root.cellGap

            Repeater {
                model: root.gridDays

                delegate: DayCell {
                    required property var modelData
                    width: root.cellSize
                    height: root.cellSize
                    barHeight: root.barHeight
                    dayLabel: String(modelData.day)
                    inMonth: modelData.inMonth
                    isToday: root.sameDay(modelData.date, clock.date)
                    isSelected: root.sameDay(modelData.date, root.selectedDate)

                    onClicked: {
                        root.selectedDate = modelData.date;
                        if (!modelData.inMonth)
                            root.viewDate = new Date(modelData.date.getFullYear(),
                                                     modelData.date.getMonth(), 1);
                    }
                }
            }
        }
    }
}
