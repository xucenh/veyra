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
// Writes edit that section directly (line-preserving python for set; a
// line-drop edit for reset, which xdg-mime cannot express). One writer
// Process, serialized; a nonzero exit is logged and the post-write reload
// restores the true file state.
// Search is tokenized AND with relevance ranking: exact extension / mime
// subtype first, then prefixes, then description words, then the current
// default app's name; ties prefer more handlers, then alphabetical.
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

    // Which row's combo is open (mime, "" = none). Owned here so opening
    // one row closes the others, clicks outside close it, and the list can
    // lock its own scrolling while a dropdown is out.
    property string openCombo: ""

    function toggleCombo(mime) {
        root.openCombo = root.openCombo === mime ? "" : mime;
    }

    function closeCombo() {
        root.openCombo = "";
    }

    // Max rows a search ever instantiates (delegate perf). The unfiltered
    // browse list is uncapped, like before.
    readonly property int resultLimit: 400

    readonly property var filtered: {
        const rawQ = root.query.trim().toLowerCase();
        const g = root.groupFilter;
        // Depend on these so the list re-evaluates when defaults/handlers change.
        const list = root.entries;
        root.userDefaults;
        root.entryById;
        const toks = rawQ === "" ? [] : rawQ.split(/\s+/).filter(t => t !== "");
        const scored = [];
        for (const e of list) {
            if (g !== "all" && e.group !== g)
                continue;
            let score = 0;
            if (toks.length > 0) {
                score = root.matchScore(e, toks);
                if (score < 0)
                    continue;
            }
            scored.push([score, e]);
        }
        scored.sort((a, b) => (a[0] - b[0])
            || (b[1].handlers.length - a[1].handlers.length)
            || (a[1].mime < b[1].mime ? -1 : a[1].mime > b[1].mime ? 1 : 0));
        const cap = toks.length > 0 ? root.resultLimit : scored.length;
        return scored.slice(0, cap).map(s => s[1]);
    }

    // AND over tokens; -1 when any token matches nothing. Lower is better.
    function matchScore(e, toks) {
        let total = 0;
        for (const t of toks) {
            const s = root.tokenScore(e, t);
            if (s < 0)
                return -1;
            total += s;
        }
        return total;
    }

    // One token, best-field-wins: an exact extension ("txt") or mime
    // subtype ("csv" = text/csv) outranks every substring hit, so the
    // obvious type floats above alphabetical neighbours like
    // application/x-extension-txt. Description word-prefix beats an inner
    // substring; the current default app's name is a last resort.
    function tokenScore(e, t) {
        const mime = String(e.mime || "").toLowerCase();
        const slash = mime.indexOf("/");
        const sub = slash !== -1 ? mime.slice(slash + 1) : mime;
        for (const x of (e.exts || [])) {
            if (String(x).toLowerCase() === t)
                return 0;
        }
        if (mime === t || sub === t)
            return 0;
        for (const x of (e.exts || [])) {
            if (String(x).toLowerCase().startsWith(t))
                return 10;
        }
        if (mime.startsWith(t) || sub.startsWith(t))
            return 11;
        for (const x of (e.exts || [])) {
            if (String(x).toLowerCase().indexOf(t) !== -1)
                return 20;
        }
        if (mime.indexOf(t) !== -1)
            return 21;
        const desc = String(e.desc || "").toLowerCase();
        const words = desc.split(/[^a-z0-9]+/);
        for (const w of words) {
            if (w !== "" && w.startsWith(t))
                return 30;
        }
        if (desc.indexOf(t) !== -1)
            return 40;
        if (root.appName(root.effectiveOf(e)).toLowerCase().indexOf(t) !== -1)
            return 50;
        return -1;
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
    // Deliberately NOT started at shell boot: it reads ~1100 XML files and the
    // result is only used by the settings window's MIME tab. SettingsWindow
    // calls this when that tab is opened, so the boot path stays free of it.
    function ensureIndex() {
        root.rebuildEntries();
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
        "# user-local cache wins over the system one (read last, overwrite)",
        "                if k and ids:",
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

    // ── Writes (serialized: one file edit at a time) ──
    // Set and reset both edit mimeapps.list [Default Applications] directly
    // (line-preserving python, the same file xdg-mime writes). No xdg-mime
    // dependency and no silent PATH failures: a nonzero exit is logged and
    // the post-write reload restores the true file state, self-correcting
    // the optimistic UI below.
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
            writer.command = ["python3", "-c", root.setScript, op.mime, op.id, root.mimeappsPath];
        else
            writer.command = ["python3", "-c", root.resetScript, op.mime, root.mimeappsPath];
        writer.running = true;
    }

    readonly property string setScript: [
        "import sys",
        "mime, did, path = sys.argv[1], sys.argv[2], sys.argv[3]",
        "header = \"[Default Applications]\"",
        "if not mime or \"/\" not in mime or not did or not did.endswith(\".desktop\"):",
        "    sys.exit(2)",
        "if \"\\n\" in mime or \"\\n\" in did or \"=\" in did or \";\" in did or \"/\" in did:",
        "    sys.exit(2)",
        "try:",
        "    text = open(path, errors=\"ignore\").read()",
        "except Exception:",
        "    text = \"\"",
        "lines = text.split(\"\\n\") if text != \"\" else []",
        "if lines and lines[-1] == \"\":",
        "    lines = lines[:-1]",
        "key = mime + \"=\"",
        "val = mime + \"=\" + did + \";\"",
        "out = []",
        "sec = None",
        "sec_idx = -1",
        "done = False",
        "for ln in lines:",
        "    s = ln.strip()",
        "    if s.startswith(\"[\") and s.endswith(\"]\"):",
        "        sec = s",
        "        if sec == header and sec_idx == -1:",
        "            sec_idx = len(out)",
        "        out.append(ln)",
        "        continue",
        "    if sec == header and s.startswith(key):",
        "        if not done:",
        "            out.append(val)",
        "            done = True",
        "        continue",
        "    out.append(ln)",
        "if not done:",
        "    if sec_idx == -1:",
        "        if out:",
        "            out.append(\"\")",
        "        out.append(header)",
        "        out.append(val)",
        "    else:",
        "        out.insert(sec_idx + 1, val)",
        "open(path, \"w\").write(\"\\n\".join(out) + \"\\n\")"
    ].join("\n")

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
            if (writer.exitCode !== 0)
                console.log("[MimeApps] write failed, exit", writer.exitCode);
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

    function entryFor(mime) {
        for (const e of root.entries) {
            if (e.mime === mime)
                return e;
        }
        return null;
    }

    Component.onCompleted: {
        // Cheap desktop-entry map only. The expensive MIME index is lazy
        // (ensureIndex, called by the settings window's MIME tab).
        root.rebuildEntries();
    }
}
