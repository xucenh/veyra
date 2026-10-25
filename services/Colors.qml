pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property var roles: [
        "background", "error", "error_container",
        "inverse_on_surface", "inverse_primary", "inverse_surface",
        "on_background", "on_error", "on_error_container",
        "on_primary", "on_primary_container", "on_primary_fixed",
        "on_primary_fixed_variant", "on_secondary", "on_secondary_container",
        "on_secondary_fixed", "on_secondary_fixed_variant", "on_surface",
        "on_surface_variant", "on_tertiary", "on_tertiary_container",
        "on_tertiary_fixed", "on_tertiary_fixed_variant", "outline",
        "outline_variant", "primary", "primary_container", "primary_fixed",
        "primary_fixed_dim", "scrim", "secondary", "secondary_container",
        "secondary_fixed", "secondary_fixed_dim", "shadow", "source_color",
        "surface", "surface_bright", "surface_container",
        "surface_container_high", "surface_container_highest",
        "surface_container_low", "surface_container_lowest", "surface_dim",
        "surface_tint", "surface_variant", "tertiary", "tertiary_container",
        "tertiary_fixed", "tertiary_fixed_dim"
    ]

    property int revision: 0

    property color background: "#141218"
    property color error: "#f2b8b5"
    property color error_container: "#8c1d18"
    property color inverse_on_surface: "#1d1b20"
    property color inverse_primary: "#6750a4"
    property color inverse_surface: "#fef7ff"
    property color on_background: "#e6e0e9"
    property color on_error: "#601410"
    property color on_error_container: "#f9dedc"
    property color on_primary: "#381e72"
    property color on_primary_container: "#e6e0e9"
    property color on_primary_fixed: "#381e72"
    property color on_primary_fixed_variant: "#381e72"
    property color on_secondary: "#381e72"
    property color on_secondary_container: "#e6e0e9"
    property color on_secondary_fixed: "#381e72"
    property color on_secondary_fixed_variant: "#381e72"
    property color on_surface: "#e6e0e9"
    property color on_surface_variant: "#cac4cf"
    property color on_tertiary: "#381e72"
    property color on_tertiary_container: "#e6e0e9"
    property color on_tertiary_fixed: "#381e72"
    property color on_tertiary_fixed_variant: "#381e72"
    property color outline: "#948f99"
    property color outline_variant: "#49454e"
    property color primary: "#d0bcff"
    property color primary_container: "#4f378b"
    property color primary_fixed: "#4f378b"
    property color primary_fixed_dim: "#d0bcff"
    property color scrim: "#000000"
    property color secondary: "#ccc2dc"
    property color secondary_container: "#2b292f"
    property color secondary_fixed: "#ccc2dc"
    property color secondary_fixed_dim: "#ccc2dc"
    property color shadow: "#000000"
    property color source_color: "#d0bcff"
    property color surface: "#141218"
    property color surface_bright: "#36343a"
    property color surface_container: "#211f24"
    property color surface_container_high: "#2b292f"
    property color surface_container_highest: "#36343a"
    property color surface_container_low: "#1d1b20"
    property color surface_container_lowest: "#100e14"
    property color surface_dim: "#141218"
    property color surface_tint: "#d0bcff"
    property color surface_variant: "#49454e"
    property color tertiary: "#ccc2dc"
    property color tertiary_container: "#2b292f"
    property color tertiary_fixed: "#ccc2dc"
    property color tertiary_fixed_dim: "#ccc2dc"

    function applyJson(json) {
        let data;
        try {
            data = JSON.parse(json);
        } catch (e) {
            console.warn("Colors: bad JSON: " + e);
            return;
        }
        for (const role of roles) {
            if (data[role] !== undefined)
                root[role] = data[role];
        }
        revision++;
    }

    // Read matugen.colors in-process for the first frame (no qsnative fork).
    // The daemon's watch thread keeps pushing later regenerations over IPC
    // (`colors update`), so this is only the initial synchronous-ish path.
    function applyText(text) {
        const data = ({});
        let found = 0;
        for (const raw of String(text || "").split("\n")) {
            const line = raw.trim();
            if (line === "" || line.startsWith("#"))
                continue;
            const sep = line.indexOf(":");
            if (sep <= 0)
                continue;
            const key = line.slice(0, sep).trim();
            const val = line.slice(sep + 1).trim();
            if (key === "" || val === "")
                continue;
            data[key] = val;
            found++;
        }
        if (found > 0)
            root.applyJson(JSON.stringify(data));
    }

    FileView {
        id: colorsFile
        path: Quickshell.shellDir + "/matugen.colors"
        onLoaded: root.applyText(this.text())
    }

    IpcHandler {
        target: "colors"
        function update(json: string): void {
            root.applyJson(json);
        }
    }
}
