import QtQuick
import QtQuick.Shapes

// Full-width sticky bar border. A Rectangle's `border` would stroke a top
// hairline across the screen edge, so this draws the BOTTOM edge (and bottom
// corner arcs, should the full-width bar ever round) only. Every other bar
// state — floating, island, or notched/inset sticky — draws its own continuous
// outline in BarPopup, sides included. SVG path, because the arc sweep flags
// are unambiguous there.
Item {
    id: root

    // Pill corner radius (0 = square). The path is inset by half the stroke so
    // the line stays inside the pill.
    property real radius: 0
    property real thickness: 0
    property color color: "transparent"

    visible: root.thickness > 0

    readonly property string pathData: {
        const t = root.thickness;
        const x0 = t / 2;
        const y0 = t / 2;
        const x1 = root.width - t / 2;
        const y1 = root.height - t / 2;
        const r = Math.max(0, Math.min(root.radius - t / 2, (y1 - y0) / 2, (x1 - x0) / 2));
        const n = v => Math.round(v * 100) / 100;
        // r === 0 (square shell): a zero-radius arc is degenerate SVG, so emit
        // the plain bottom line instead.
        let d = r > 0.5
            ? "M " + n(x0) + " " + n(y1 - r)
                + " A " + n(r) + " " + n(r) + " 0 0 0 " + n(x0 + r) + " " + n(y1)
                + " L " + n(x1 - r) + " " + n(y1)
                + " A " + n(r) + " " + n(r) + " 0 0 0 " + n(x1) + " " + n(y1 - r)
            : "M " + n(x0) + " " + n(y1) + " L " + n(x1) + " " + n(y1);
        return d;
    }

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.color
            strokeWidth: root.thickness
            capStyle: ShapePath.FlatCap
            joinStyle: ShapePath.RoundJoin

            PathSvg {
                path: root.pathData
            }
        }
    }
}
