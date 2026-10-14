pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// System MIME database + default-application routing (XDG).
//
// Universe = ALL mime types: /usr/share/mime/types union every MimeType=
// declared by installed desktop files (this also pulls in x-scheme-handler/*
// and other types the freedesktop db never lists). Each row carries a plain-English
// description (first <comment> from the mime XML), filename extensions
// (globs2), installed handlers, and the system default (mimeinfo.cache).
// Quickshell's DesktopEntry exposes no MimeType property, so handlers are
// parsed from the desktop files directly by the index script.
//
// User defaults are read straight from ~/.config/mimeapps.list
// ([Default Applications]) — the same file `xdg-mime` writes — so no per-type
// `xdg-mime query` fork is needed (1130 types would mean 1130 forks).
// Writes go through `xdg-mime default` (set) and a line-drop edit (reset,
// which xdg-mime cannot express). One writer Process, serialized.
Singleton {
    id: root

    readonly property string mimeappsPath: (Quickshell.env("HOME") || "") + "/.config/mimeapps.list"

    // Full index. Plain data only: {mime, group, desc, exts[], handlers[],
    // sysDefault}. Handler names/icons resolve live via entryById at render
    // time (never stored — DesktopEntry objects churn on rescan).
    property var entries: []
    property bool ready: false

    // mime -> desktop id, from mimeapps.list [Default Applications].
    property var userDefaults: ({})

    // Filter state (owned here so the row delegates stay dumb).
    property string query: ""
    property string groupFilter: "all"

    readonly property int totalCount: entries.length

    readonly property var chips: ["all", "text", "image", "audio", "video", "application", "font", "model", "other"]

    function groupOf(mime) {
        const top = String(mime || "").split("/")[0];
        return ["text", "image", "audio", "video", "application", "font", "model"].indexOf(top) !== -1 ? top : "other";
    }

    function setQuery(t) {
        if (t === root.query)
            return;
        root.query = t;
    }

    function setGroup(g) {
        if (g === root.groupFilter)
            return;
        root.groupFilter = g;
    }

    readonly property var filtered: {
        const q = root.query.trim().toLowerCase();
        const g = root.groupFilter;
        // Depend on these so the list re-evaluates when defaults/handlers change.
        const list = root.entries;
        root.userDefaults;
        root.entryById;
        const out = [];
        for (const e of list) {
            if (g !== "all" && e.group !== g)
                continue;
            if (q !== "") {
                const hay = (e.mime + " " + e.desc + " " + e.exts.join(" ") + " " + root.appName(root.effectiveOf(e))).toLowerCase();
                if (hay.indexOf(q) === -1)
                    continue;
            }
            out.push(e);
        }
        return out;
    }

    function effectiveOf(e) {
        if (!e)
            return "";
        const u = root.userDefaults[e.mime];
        if (u && u !== "")
            return u;
        return e.sysDefault || "";
    }

    function hasUserDefault(mime) {
        const u = root.userDefaults[mime];
        return u !== undefined && u !== "";
    }

    function prettyId(id) {
        let s = String(id || "");
        if (s.endsWith(".desktop"))
            s = s.slice(0, -8);
        return s;
    }

    function appName(id) {
        if (!id)
            return "";
        const e = root.entryById[id];
        if (e && e.name)
            return e.name;
        return root.prettyId(id);
    }

    function appIcon(id) {
        if (!id)
            return "";
        const e = root.entryById[id];
        if (e && e.icon)
            return Quickshell.iconPath(e.icon, true);
        return "";
    }

    // ── Desktop-entry index (for live names/icons) ──
    readonly property var apps: DesktopEntries.applications.values
    property var entryById: ({})

    function rebuildEntries() {
        const map = {};
        for (const e of root.apps) {
            if (e && e.id)
                map[e.id] = e;
        }
        root.entryById = map;
    }

    Timer {
        id: rebuildTimer
        interval: 250
        repeat: false
        onTriggered: root.rebuildEntries()
    }
    onAppsChanged: rebuildTimer.restart()

    // ── Full MIME index (one python3 fork) ──
    function ensureIndex() {
        if (!root.ready && !indexProc.running)
            indexProc.running = true;
    }

    readonly property var indexScript: [
        "import os, re, glob",
        "types = []",
        "try:",
        "    types = [l.strip() for l in open(\"/usr/share/mime/types\") if \"/\" in l]",
        "except Exception:",
        "    types = []",
        "exts = {}",
        "try:",
        "    for ln in open(\"/usr/share/mime/globs2\"):",
        "        ln = ln.strip()",
        "        if not ln or ln.startswith(\"#\"):",
        "            continue",
        "        p = ln.split(\":\")",
        "        if len(p) >= 3:",
        "            mime = p[1]",
        "            pat = \":\".join(p[2:])",
        "            if pat.startswith(\"*.\") and \"*\" not in pat[2:] and \"/\" not in pat:",
        "                e = pat[2:].lower()",
        "                lst = exts.setdefault(mime, [])",
        "                if e and e not in lst:",
        "                    lst.append(e)",
        "except Exception:",
        "    pass",
        "handlers = {}",
        "seen = set()",
        "dirst = [\"/usr/share/applications\", os.path.expanduser(\"~/.local/share/applications\"), \"/var/lib/flatpak/exports/share/applications\", os.path.expanduser(\"~/.local/share/flatpak/exports/share/applications\")]",
        "for d in dirst:",
        "    try:",
        "        files = glob.glob(os.path.join(d, \"*.desktop\"))",
        "    except Exception:",
        "        continue",
        "    for fp in files:",
        "        did = os.path.basename(fp)",
        "        if did in seen:",
        "            continue",
        "        seen.add(did)",
        "        try:",
        "            with open(fp, errors=\"ignore\") as f:",
        "                for ln in f:",
        "                    if ln.startswith(\"MimeType=\"):",
        "                        for m in ln[9:].strip().strip(\";\").split(\";\"):",
        "                            m = m.strip()",
        "                            if m:",
        "                                handlers.setdefault(m, []).append(did)",
        "                        break",
        "        except Exception:",
        "            pass",
        "sysdef = {}",
        "for p in [\"/usr/share/applications/mimeinfo.cache\", os.path.expanduser(\"~/.local/share/applications/mimeinfo.cache\")]:",
        "    try:",
        "        with open(p, errors=\"ignore\") as f:",
        "            for ln in f:",
        "                ln = ln.strip()",
        "                if not ln or ln.startswith(\"[\") or \"=\" not in ln:",
        "                    continue",
        "                k, v = ln.split(\"=\", 1)",
        "                ids = [x for x in v.split(\";\") if x]",
        "                if k and ids and k not in sysdef:",
        "                    sysdef[k] = ids[0]",
        "    except Exception:",
        "        pass",
        "def comment(m):",
        "    if \"/\" not in m:",
        "        return \"\"",
        "    t, s = m.split(\"/\", 1)",
        "    try:",
        "        with open(\"/usr/share/mime/\" + t + \"/\" + s + \".xml\", errors=\"ignore\") as f:",
        "            for ln in f:",
        "                mm = re.search(\"<comment>([^<]+)</comment>\", ln)",
        "                if mm:",
        "                    return mm.group(1)",
        "    except Exception:",
        "        pass",
        "    return \"\"",
        "uni = set(types) | set(handlers.keys())",
        "rows = []",
        "for m in sorted(uni):",
        "    c = comment(m)",
        "    if not c:",
        "        c = m.split(\"/\")[-1].replace(\"-\", \" \").replace(\"_\", \" \")",
        "    c = c.replace(\"\\t\", \" \").replace(\"\\n\", \" \")",
        "    e = \",\".join(exts.get(m, [])[:6])",
        "    h = \",\".join(sorted(set(handlers.get(m, [])))[:24])",
        "    rows.append(m + \"\\t\" + c + \"\\t\" + e + \"\\t\" + h + \"\\t\" + sysdef.get(m, \"\"))",
        "print(\"\\n\".join(rows))"
    ].join("\n")

    Process {
        id: indexProc
        running: false
        command: ["python3", "-c", root.indexScript]
        stdout: StdioCollector {
            onStreamFinished: root.applyIndex(this.text)
        }
    }

    function applyIndex(text) {
        const out = [];
        for (const line of String(text || "").split("\n")) {
            if (line === "")
                continue;
            const f = line.split("\t");
            if (f.length < 5 || f[0].indexOf("/") === -1)
                continue;
            out.push({
                mime: f[0],
                group: root.groupOf(f[0]),
                desc: f[1] !== "" ? f[1] : f[0],
                exts: f[2] !== "" ? f[2].split(",") : [],
                handlers: f[3] !== "" ? f[3].split(",") : [],
                sysDefault: f[4] || ""
            });
        }
        root.entries = out;
        root.ready = true;
    }

    // ── User defaults (mimeapps.list, watched) ──
    FileView {
        id: mimeappsFile
        path: root.mimeappsPath
        onLoaded: root.applyMimeapps(this.text())
    }

    function applyMimeapps(text) {
        const map = {};
        let inDefaults = false;
        for (const raw of String(text || "").split("\n")) {
            const line = raw.trim();
            if (line === "")
                continue;
            if (line.startsWith("[")) {
                inDefaults = line === "[Default Applications]";
                continue;
            }
            if (!inDefaults || line.startsWith("#"))
                continue;
            const eq = line.indexOf("=");
            if (eq === -1)
                continue;
            const k = line.slice(0, eq).trim();
            const v = line.slice(eq + 1).split(";").map(s => s.trim()).filter(s => s !== "");
            if (k !== "" && v.length > 0)
                map[k] = v[0];
        }
        root.userDefaults = map;
    }

    function reloadDefaults() {
        mimeappsFile.reload();
    }

    // ── Writes (serialized: one xdg-mime at a time) ──
    property var opQueue: []
    property bool opBusy: false

    function enqueue(op) {
        root.opQueue = root.opQueue.concat([op]);
        root.pumpOps();
    }

    function pumpOps() {
        if (root.opBusy || root.opQueue.length === 0)
            return;
        const op = root.opQueue[0];
        root.opQueue = root.opQueue.slice(1);
        root.opBusy = true;
        if (op.kind === "set")
            writer.command = ["xdg-mime", "default", op.id, op.mime];
        else
            writer.command = ["python3", "-c", root.resetScript, op.mime, root.mimeappsPath];
        writer.running = true;
    }

    readonly property string resetScript: [
        "import sys",
        "mime = sys.argv[1]",
        "path = sys.argv[2]",
        "prefix = mime + \"=\"",
        "try:",
        "    lines = open(path, errors=\"ignore\").read().split(\"\\n\")",
        "except Exception:",
        "    sys.exit(0)",
        "indef = False",
        "out = []",
        "for ln in lines:",
        "    s = ln.strip()",
        "    if s.startswith(\"[\"):",
        "        indef = (s == \"[Default Applications]\")",
        "        out.append(ln)",
        "        continue",
        "    if indef and s.startswith(prefix):",
        "        continue",
        "    out.append(ln)",
        "open(path, \"w\").write(\"\\n\".join(out))"
    ].join("\n")

    Process {
        id: writer
        running: false
        command: ["true"]
        onExited: {
            root.opBusy = false;
            root.reloadDefaults();
            root.pumpOps();
        }
    }

    function setDefault(mime, id) {
        if (!mime || !id)
            return;
        // Optimistic: show the new default instantly; the file reload
        // confirms it on completion.
        const next = Object.assign({}, root.userDefaults);
        next[mime] = id;
        root.userDefaults = next;
        root.enqueue({ kind: "set", mime: mime, id: id });
    }

    function resetDefault(mime) {
        if (!mime)
            return;
        const next = Object.assign({}, root.userDefaults);
        delete next[mime];
        root.userDefaults = next;
        root.enqueue({ kind: "reset", mime: mime });
    }

    // Open a throwaway sample file with the default handler, proving the
    // routing works. Extension comes from globs2; dir/extension travel as
    // positional argv (never interpolated), same pattern as the screenshot
    // capture wrappers.
    function testOpen(mime) {
        const e = root.entryFor(mime);
        if (!e || e.exts.length === 0)
            return;
        if (root.effectiveOf(e) === "")
            return;
        Quickshell.execDetached({
            command: ["sh", "-c",
                'd="$1"; e="$2"; mkdir -p "$d"; f="$d/sample.$e"; [ -e "$f" ] || : > "$f"; xdg-open "$f"',
                "sh", "/tmp/quickshell-mime-test", e.exts[0]]
        });
    }

    function entryFor(mime) {
        for (const e of root.entries) {
            if (e.mime === mime)
                return e;
        }
        return null;
    }

    Component.onCompleted: {
        root.rebuildEntries();
        root.ensureIndex();
    }
}
