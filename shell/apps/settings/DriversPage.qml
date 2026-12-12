
// Drivers: the NVIDIA graphics driver. Shows the GPU, the driver packages Ubuntu offers for it, which one
// is installed and which one is running, and installs or switches on demand. Reading needs nothing
// (drivers.py); changes go through the root helper /usr/libexec/ultimit/drivers-helper via pkexec
// (polkit org.ultimit.drivers: every change asks for a password). A switch takes effect after a restart:
// until then the loaded module and the installed libraries differ, and the page says so. The sleep/wake
// workaround (a modprobe option + the nvidia suspend services off) is a switch here too. Nothing else in
// Ultimit changes the GPU driver: updates and the installers leave it alone after the first install.
// With ULTIMIT_DRY_RUN=1 nothing is changed; DRIVERS_FAKE_DIR=<dir> shows captured data (see drivers.py).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../.."
import "../accessory"
import "../../components"

Page {
    id: pg
    title: "Drivers"
    subtitle: "Choose the graphics driver. Updates never change it; only this page does."

    readonly property string script: Quickshell.shellPath("apps/settings/drivers.py")
    readonly property string helper: "/usr/libexec/ultimit/drivers-helper"

    property var st: ({})            // drivers.py status
    property bool loading: false
    property string busy: ""         // "", "switch", "workaround", "setup"
    property real pct: -1            // progress of the running job, -1 = unknown
    property string msg: ""
    property string result: ""
    property color resultColor: Theme.dim
    property var setupCmd: null

    readonly property var offered: st.offered || []
    readonly property bool hasDriver: !!st.installed
    readonly property var wa: st.workaround || ({ on: false, supported: false })
    // a change from this window (busy) or from another one (st.changing): nothing else may start, restart included
    readonly property bool idle: busy === "" && st.changing !== true

    function reload() {
        if (loading) return;
        loading = true;
        statusProc.running = true;
    }
    Component.onCompleted: { reload(); setupProc.running = true; }

    function branchLabel(d) { return d.branch + (d.open ? " (open)" : " (proprietary)"); }
    function rowNote(d) {
        const n = [];
        if (d.installed) { if (st.installed) n.push("version " + st.installed.version); }
        else if (d.package === st.previous) n.push("switch back to the one you had before");
        if (d.recommended) n.push("recommended by Ubuntu");
        if (!d.installed && d.candidate) n.push("version " + d.candidate);
        return n.join(" · ");
    }

    // ---- reading ----
    Process {
        id: statusProc
        command: ["python3", pg.script, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { pg.st = JSON.parse(text); } catch (e) { pg.st = { error: "Could not read the driver status." }; }
                pg.loading = false;
            }
        }
    }
    Process {
        id: setupProc
        command: ["python3", pg.script, "setup"]
        stdout: StdioCollector { onStreamFinished: { try { pg.setupCmd = JSON.parse(text); } catch (e) {} } }
    }

    // ---- jobs: one at a time; the helper prints JSON lines ----
    function start(kind, argv, okText) {
        if (busy !== "") return;
        result = "";
        if (SetSys.dryRun) { console.log("[dry-run] " + argv.join(" ")); result = "Dry run: nothing changed."; return; }
        busy = kind; pct = -1; msg = ""; job.okText = okText; job.err = "";
        job.command = argv;
        job.running = true;
    }
    Process {
        id: job
        property string okText: ""
        property string err: ""
        stdout: SplitParser {
            onRead: line => {
                let o = null;
                try { o = JSON.parse(line); } catch (e) {}
                if (o && o.stage !== undefined) { pg.pct = o.pct; pg.msg = o.msg; if (o.stage === "workaround" || (o.stage === "install" && o.pct === 100)) job.note = o.msg; return; }
                if (o && o.ok !== undefined) { if (!o.ok) job.err = o.error || "failed"; return; }
            }
        }
        property string note: ""
        stderr: SplitParser { onRead: line => { if (line.trim() !== "") job.err = line.trim(); } }
        onExited: code => {
            // pkexec: 126 = the password prompt was dismissed, 127 = not authorized
            const viaPkexec = job.command[0] === "pkexec";
            if (code === 0 && job.err === "") {
                pg.result = job.note !== "" ? job.note : job.okText; pg.resultColor = Theme.ok;
            } else if (viaPkexec && (code === 126 || code === 127)) {
                pg.result = "Cancelled."; pg.resultColor = Theme.dim;
            } else {
                pg.result = job.err || ("Failed (exit " + code + ")."); pg.resultColor = Theme.bad;
            }
            job.note = "";
            pg.busy = ""; pg.pct = -1; pg.msg = "";
            pg.reload();
        }
    }

    function switchTo(d) {
        start("switch", ["pkexec", helper, "install", d.package],
              branchLabel(d) + " installed. Restart to use it.");
    }
    function setWorkaround(on) {
        start("workaround", ["pkexec", helper, "workaround", on ? "on" : "off"],
              "Sleep/wake workaround " + (on ? "on" : "off") + ". It takes effect at the next restart.");
    }
    function setupHelper() { if (setupCmd) start("setup", ["pkexec"].concat(setupCmd.argv), "Drivers are set up."); }

    // ================= summary =================
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: sum.implicitHeight + 28
        color: Theme.panel2
        border.color: st.needsReboot ? Theme.warn : Theme.line
        ColumnLayout {
            id: sum
            x: 16; y: 14; width: parent.width - 32
            spacing: 6
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Rectangle { width: 8; height: 8; color: st.needsReboot ? Theme.warn : st.hasNvidia ? Theme.ok : Theme.dim }
                Text {
                    Layout.fillWidth: true
                    text: pg.loading && st.hasNvidia === undefined ? "Checking…"
                        : st.error ? "Could not read the driver status"
                        : !st.hasNvidia ? "No NVIDIA graphics card found"
                        : st.gpu
                    color: Theme.fg
                    font.family: Theme.display; font.pixelSize: Theme.ds(14); font.letterSpacing: Theme.dt(1)
                }
                PowerButton {
                    visible: st.needsReboot === true
                    text: "Restart"; confirm: true
                    enabled: pg.idle      // restarting in the middle of a driver change can leave no driver at all
                    onActivated: Quickshell.execDetached([Quickshell.shellPath("bin/ultimit-reopen"), "--reboot"])   // keeps "Reopen windows"
                }
            }
            Text {
                visible: st.hasNvidia === true
                Layout.fillWidth: true; wrapMode: Text.WordWrap
                color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                text: "Running " + (st.running || "none loaded")
                    + "  ·  Installed " + (st.installed ? st.installed.version + " (" + st.installed.package + ")" : "none")
            }
            Text {
                visible: st.needsReboot === true
                Layout.fillWidth: true; wrapMode: Text.WordWrap
                color: Theme.warn; font.family: Theme.ui; font.pixelSize: Theme.type.label
                text: "Restart to finish switching" + (st.installed ? " to " + st.installed.version : "")
                    + ". Until then the running driver (" + (st.running || "none") + ") and the installed libraries differ, so new graphics programs may not start."
            }
            ColumnLayout {
                visible: pg.busy !== ""
                Layout.fillWidth: true
                spacing: 4
                Rectangle {
                    Layout.fillWidth: true; height: 2; color: Theme.line
                    Rectangle {
                        height: parent.height; color: Theme.accent
                        width: pg.pct >= 0 ? parent.width * pg.pct / 100 : parent.width * 0.3
                        x: pg.pct >= 0 ? 0 : (parent.width - width) * (0.5 + 0.5 * Math.sin(ind.t))
                    }
                }
                Text {
                    Layout.fillWidth: true; elide: Text.ElideRight
                    text: pg.msg || "Working…"; color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                }
                Timer { id: ind; property real t: 0; interval: 30; repeat: true; running: pg.busy !== "" && pg.pct < 0; onTriggered: t += 0.06 }
            }
            Text {
                visible: st.changing === true && pg.busy === ""
                Layout.fillWidth: true; wrapMode: Text.WordWrap
                text: "A driver change is running. You can leave this page; it keeps going. Don't restart until it is done."
                color: Theme.warn; font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
            Text {
                visible: pg.result !== "" && pg.busy === ""
                Layout.fillWidth: true; wrapMode: Text.WordWrap
                text: pg.result; color: pg.resultColor; font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
        }
    }
    // a change started elsewhere (another Settings window, a terminal): follow it until it is done
    Timer { interval: 3000; repeat: true; running: pg.st.changing === true && pg.busy === ""; onTriggered: pg.reload() }

    // ================= one-time setup (root helper) =================
    Rectangle {
        visible: st.helper === false
        Layout.fillWidth: true
        implicitHeight: setupCol.implicitHeight + 28
        color: Theme.field; border.color: Theme.warn
        ColumnLayout {
            id: setupCol
            x: 16; y: 14; width: parent.width - 32
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true; wrapMode: Text.WordWrap
                    text: "One-time setup: changing the driver needs a small helper installed in the system. Every change still asks for your password."
                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: Theme.type.label
                }
                ChamferButton {
                    primary: true
                    text: pg.busy === "setup" ? "Setting up…" : "Set up"
                    enabled: pg.busy === "" && pg.setupCmd !== null
                    onClicked: pg.setupHelper()
                }
            }
            Text {
                Layout.fillWidth: true; wrapMode: Text.WrapAnywhere
                text: pg.setupCmd ? pg.setupCmd.display : ""
                color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
            }
        }
    }

    // ================= drivers =================
    SectionLabel { visible: st.hasNvidia === true; text: "Graphics driver"; Layout.fillWidth: true }
    Text {
        visible: st.hasNvidia === true && pg.offered.length === 0
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        text: st.ubuntuDrivers === false
            ? "Ubuntu's driver list isn't available (is ubuntu-drivers installed?), so the driver can't be changed here. What is installed and running is shown above."
            : "Ubuntu offers no desktop driver for this card."
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
    }
    ColumnLayout {
        visible: st.hasNvidia === true
        Layout.fillWidth: true
        spacing: 0
        Repeater {
            model: pg.offered
            delegate: ItemRow {
                required property var modelData
                implicitHeight: 52
                selected: modelData.installed
                title: pg.branchLabel(modelData)
                subtitle: pg.rowNote(modelData)
                badge: modelData.installed ? "installed" : ""
                badgeColor: Theme.ok
                PowerButton {
                    visible: !modelData.installed && st.helper !== false
                    text: pg.hasDriver ? "Switch" : "Install"; confirm: true
                    enabled: pg.idle
                    onActivated: pg.switchTo(modelData)
                }
            }
        }
    }
    Text {
        visible: st.hasNvidia === true && pg.offered.length > 0
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        text: (pg.hasDriver ? "Switching removes " + st.installed.package + " and installs the one you pick. " : "")
            + "Press twice to confirm. The change takes effect after a restart."
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
    }

    // ================= sleep/wake workaround =================
    SectionLabel { visible: st.hasNvidia === true; text: "Sleep and wake"; Layout.fillWidth: true }
    ToggleRow {
        visible: st.hasNvidia === true
        Layout.fillWidth: true
        text: "Sleep/wake workaround"
        checked: pg.wa.on
        enabled: pg.idle && st.helper !== false && (pg.wa.supported || pg.wa.on)
        onToggled: v => pg.setWorkaround(v)
    }
    Text {
        visible: st.hasNvidia === true
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        text: pg.wa.supported
            ? "Keeps some PCs from freezing when they wake from sleep: the driver handles suspend and resume itself and the nvidia suspend services stay off. Takes effect at the next restart."
            : "The installed driver doesn't have this option, so it can't be turned on."
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
    }
}
