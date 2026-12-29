// AccountsPanel.qml - the accounts (Claude and Codex): add, sign in / out, rename, remove, say what each is
// good at, and pick the one the open project uses. Claude: `claude auth login` in the account's own folder;
// the browser opens and normally hands the login back by itself, otherwise it shows a code to paste here.
// Codex: `codex login --device-auth`; the page asks for the code shown here.
// Antigravity (an art helper, never a lead): one sign-in per PC, `agy login --no-browser`; the page shows a code to paste here.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import "../.."
import "../accessory"

Rectangle {
    id: root
    required property var host          // the ClaudeWindow

    implicitHeight: col.implicitHeight + 40
    color: Theme.bg1
    Keys.onEscapePressed: if (!login) host.overlay = ""

    // ---- signing in ----
    property var login: null            // the running ai.py login process
    property string loginId: ""
    property string loginUrl: ""
    property bool askCode: false
    property string showCode: ""        // Codex: the code to type on the sign-in page
    property string loginMsg: ""
    property string loginErr: ""
    function signIn(id, console_) {
        cancelLogin();
        const codex = (Claude.account(id) || {}).provider === "codex";
        const google = (Claude.account(id) || {}).provider === "antigravity";
        loginId = id; loginUrl = ""; askCode = false; showCode = "";
        loginMsg = codex ? "Getting a sign-in code from OpenAI…" : "Opening the sign-in page in your browser…"; loginErr = "";
        login = Claude.stream(["login", id].concat(console_ ? ["console"] : []), o => {
            if (o.ev === "url" && google) { root.loginUrl = o.url; Qt.openUrlExternally(o.url); root.loginMsg = "Sign in with Google on the page that opened, then paste the code it shows below."; }
            else if (o.ev === "url") { root.loginUrl = o.url; if (codex) { Qt.openUrlExternally(o.url); root.loginMsg = "Sign in on the page that opened, then enter the code below there."; } }
            else if (o.ev === "code" && o.code) root.showCode = o.code;
            else if (o.ev === "code") root.askCode = true;
            else if (o.ev === "line") root.loginMsg = o.text;
            else if (o.ev === "done") {
                root.login = null;
                if (o.ok) { root.loginId = ""; Claude.setStatus(id, o.status); }
                else root.loginErr = o.err;
            }
        });
    }
    function sendCode() {
        if (login && codeEntry.text.trim() !== "") { login.write(codeEntry.text.trim() + "\n"); codeEntry.text = ""; loginMsg = "Checking the code…"; askCode = false; }
    }
    function cancelLogin() { if (login) { login.onEvent = null; login.running = false; login = null; } loginId = ""; loginErr = ""; }
    Component.onDestruction: cancelLogin()
    function add(kind) {
        if (newName.text.trim() === "" && kind !== "antigravity" && kind !== "local") return;
        Claude.run(["account-add", newName.text.trim() || (kind === "local" ? "Local" : "Antigravity"), kind], o => {
            newName.text = "";
            if (!o.ok) return;
            if (kind === "local") {   // nothing to sign in to: show its server and model
                Claude.reload(() => { Claude.checkAccount(o.account.id); root.localEdit = o.account.id; });
                return;
            }
            // Antigravity uses this PC's one sign-in: only sign in when it isn't already
            if (kind === "antigravity")
                Claude.reload(() => Claude.run(["auth-status", o.account.id], st => {
                    if (st.ok && st.loggedIn) Claude.setStatus(o.account.id, st); else root.signIn(o.account.id, false);
                }));
            else Claude.reload(() => root.signIn(o.account.id, false));
        });
    }

    property string renaming: ""
    property string removing: ""
    property string goodAtEdit: ""
    property string localEdit: ""   // the local account whose server and model are being set

    // Codex isn't installed: install OpenAI's build for this user
    property var installing: null
    property string installMsg: ""
    function installCodex() {
        installMsg = "Installing Codex…";
        installing = Claude.stream(["install", "codex"], o => {
            if (o.ev === "line") root.installMsg = o.text;
            else if (o.ev === "done") { root.installing = null; root.installMsg = o.ok ? "" : o.err; Claude.checkCli(); }
        });
    }

    ColumnLayout {
        id: col
        x: 20; y: 20; width: parent.width - 40
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            SectionLabel { text: "Accounts"; Layout.fillWidth: true }
            SmallLink { text: "CLOSE"; onClicked: { root.cancelLogin(); root.host.overlay = ""; } }
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.Wrap
            text: "Each account is its own Claude Code or Codex folder with its own sign-in, settings and history; Antigravity uses this PC's one Google sign-in and only helps. "
                + (root.host.proj ? "\"" + root.host.proj.name + "\" uses the one marked USED HERE; its older chats keep the account they started with." : "")
            color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
        }

        ScrollView {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(accCol.implicitHeight, 360)
            clip: true
            ColumnLayout {
                id: accCol
                width: root.width - 40
                spacing: 8
                Repeater {
                    model: Claude.accounts
                    delegate: Rectangle {
                        id: acc
                        required property var modelData
                        readonly property var st: Claude.status[modelData.id] || {}
                        readonly property bool here: root.host.proj && Claude.accountFor(root.host.proj) === modelData.id
                        Layout.fillWidth: true
                        implicitHeight: accInner.implicitHeight + 20
                        color: here ? Theme.selection : Theme.field
                        ColumnLayout {
                            id: accInner
                            x: 12; y: 10; width: parent.width - 24
                            spacing: 8
                            RowLayout {
                                Layout.fillWidth: true
                                Rectangle {
                                    width: 8; height: 8
                                    color: acc.st.checking ? Theme.dim : acc.st.loggedIn ? Theme.ok : Theme.warn
                                }
                                Column {
                                    Layout.fillWidth: true
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: acc.modelData.name + (acc.here ? "   ·   USED HERE" : "")
                                        color: Theme.fg; font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
                                    }
                                    Text {
                                        width: parent.width; elide: Text.ElideMiddle
                                        text: acc.modelData.provider === "local"
                                              ? (acc.st.checking ? "checking…" : acc.st.problem ? acc.st.problem : "ready · " + acc.modelData.model)
                                                + "   ·   " + acc.modelData.url + (acc.modelData.tools ? "   ·   with tools" : "   ·   chat only")
                                              : (acc.st.checking ? "checking…" : acc.st.loggedIn
                                               ? "signed in" + (acc.st.email ? " as " + acc.st.email : "") + (acc.st.method ? " (" + acc.st.method + ")" : "")
                                               : "not signed in") + "   ·   " + root.host.kindLabel(acc.modelData.provider)
                                               + (acc.modelData.provider === "antigravity" ? ""
                                                  : "   ·   " + root.host.tilde(acc.modelData.dir || (acc.modelData.provider === "codex" ? "~/.codex" : "~/.claude")))
                                        color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                                    }
                                }
                            }
                            // what it's good at: the lead is told this, and hands it work by it
                            Text {
                                visible: root.goodAtEdit !== acc.modelData.id
                                Layout.fillWidth: true; wrapMode: Text.Wrap
                                text: "Good at: " + (acc.modelData.goodAt || "")
                                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                            }
                            RowLayout {
                                visible: root.goodAtEdit === acc.modelData.id
                                Layout.fillWidth: true
                                Entry { id: goodAtEntry; Layout.fillWidth: true; text: acc.modelData.goodAt || ""; placeholder: "e.g. pixel art, UI styling"; onAccepted: goodBtn.clicked() }
                                ChamferButton {
                                    id: goodBtn; implicitHeight: 30; text: "Save"; primary: true
                                    onClicked: Claude.run(["account-goodat", acc.modelData.id, goodAtEntry.text], () => { root.goodAtEdit = ""; Claude.reload(); })
                                }
                                ChamferButton { implicitHeight: 30; text: "Cancel"; onClicked: root.goodAtEdit = "" }
                            }
                            // rename
                            RowLayout {
                                visible: root.renaming === acc.modelData.id
                                Layout.fillWidth: true
                                Entry { id: renameEntry; Layout.fillWidth: true; text: acc.modelData.name; onAccepted: renBtn.clicked() }
                                ChamferButton {
                                    id: renBtn; implicitHeight: 30; text: "Save"; primary: true
                                    onClicked: Claude.run(["account-rename", acc.modelData.id, renameEntry.text], () => { root.renaming = ""; Claude.reload(); })
                                }
                                ChamferButton { implicitHeight: 30; text: "Cancel"; onClicked: root.renaming = "" }
                            }
                            // remove
                            ColumnLayout {
                                visible: root.removing === acc.modelData.id
                                Layout.fillWidth: true
                                Text {
                                    Layout.fillWidth: true; wrapMode: Text.Wrap
                                    text: acc.modelData.dir
                                        ? "Remove this account and delete its folder (its sign-in, settings and Claude Code history)?"
                                        : "Stop using ~/.claude here? Nothing is deleted; Claude Code itself keeps working as before."
                                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: Theme.type.body
                                }
                                Row {
                                    spacing: 8
                                    ChamferButton {
                                        implicitHeight: 30; text: "Remove"; primary: true
                                        onClicked: Claude.run(["account-remove", acc.modelData.id, "purge"], () => { root.removing = ""; Claude.reload(); })
                                    }
                                    ChamferButton { implicitHeight: 30; text: "Cancel"; onClicked: root.removing = "" }
                                }
                            }
                            // signing in
                            ColumnLayout {
                                visible: root.loginId === acc.modelData.id
                                Layout.fillWidth: true
                                spacing: 8
                                Text {
                                    Layout.fillWidth: true; wrapMode: Text.Wrap
                                    text: root.loginErr !== "" ? root.loginErr : root.loginMsg
                                    color: root.loginErr !== "" ? Theme.bad : Theme.fg
                                    font.family: Theme.ui; font.pixelSize: Theme.type.body
                                }
                                Text {
                                    visible: root.showCode !== ""
                                    text: root.showCode
                                    color: Theme.accent; font.family: Theme.mono; font.pixelSize: Theme.ds(22); font.letterSpacing: 3
                                }
                                Text {
                                    visible: root.askCode
                                    Layout.fillWidth: true; wrapMode: Text.Wrap
                                    text: "If the page shows a code after you sign in, paste it here:"
                                    color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                }
                                RowLayout {
                                    visible: root.askCode
                                    Layout.fillWidth: true
                                    Entry { id: codeEntry; Layout.fillWidth: true; mono: true; placeholder: "code"; onAccepted: root.sendCode() }
                                    ChamferButton { implicitHeight: 30; text: "Send code"; primary: true; onClicked: root.sendCode() }
                                }
                                Row {
                                    spacing: 8
                                    ChamferButton { implicitHeight: 30; text: "Open page again"; visible: root.loginUrl !== ""; onClicked: Qt.openUrlExternally(root.loginUrl) }
                                    ChamferButton {
                                        implicitHeight: 30; text: "Copy link"; visible: root.loginUrl !== ""
                                        onClicked: Quickshell.execDetached(["wl-copy", root.loginUrl])
                                    }
                                    ChamferButton { implicitHeight: 30; text: root.loginErr !== "" ? "Close" : "Cancel"; onClicked: root.cancelLogin() }
                                }
                            }
                            // actions
                            // a local model's server and model
                            Loader {
                                Layout.fillWidth: true
                                active: root.localEdit === acc.modelData.id
                                visible: active
                                sourceComponent: ColumnLayout {
                                    id: form
                                    property bool tools: !!acc.modelData.tools
                                    function save() {
                                        const id = acc.modelData.id;
                                        root.localEdit = "";
                                        Claude.run(["account-local", id, url.text, model.text, form.tools ? "1" : "0"],
                                                   () => Claude.reload(() => Claude.checkAccount(id)));
                                    }
                                    Entry { id: url; Layout.fillWidth: true; placeholder: "Server, e.g. http://127.0.0.1:11434"; Component.onCompleted: text = acc.modelData.url; onAccepted: form.save() }
                                    Entry { id: model; Layout.fillWidth: true; placeholder: "Model name"; Component.onCompleted: text = acc.modelData.model; onAccepted: form.save() }
                                    Flow {
                                        Layout.fillWidth: true; spacing: 6
                                        Repeater {
                                            model: acc.st.models || []
                                            SmallLink { required property string modelData; text: modelData; onClicked: model.text = modelData }
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true; wrapMode: Text.Wrap
                                        text: form.tools ? "With tools: it can read and edit files, run commands and lead helpers. Much slower without a graphics card, and small models make mistakes."
                                                         : "Chat only: quick answers, no access to your files or commands."
                                        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                    }
                                    Flow {
                                        Layout.fillWidth: true; spacing: 6
                                        ChamferButton { implicitHeight: 28; text: form.tools ? "Tools: on" : "Tools: off"; onClicked: form.tools = !form.tools }
                                        ChamferButton { implicitHeight: 28; text: "Save"; primary: true; onClicked: form.save() }
                                        ChamferButton { implicitHeight: 28; text: "Cancel"; onClicked: root.localEdit = "" }
                                    }
                                }
                            }
                            Flow {
                                visible: root.loginId !== acc.modelData.id && root.renaming !== acc.modelData.id && root.removing !== acc.modelData.id
                                Layout.fillWidth: true
                                spacing: 6
                                ChamferButton {
                                    implicitHeight: 28; text: "Use here"; visible: !acc.here && !!root.host.proj && Claude.canLead(acc.modelData); primary: true
                                    onClicked: {
                                        const p = root.host.proj;
                                        Claude.saveProject({ id: p.id, name: p.name, dir: p.dir, account: acc.modelData.id, model: p.model, perm: p.perm, notes: p.notes });
                                    }
                                }
                                ChamferButton { implicitHeight: 28; text: "Sign in"; visible: !acc.st.loggedIn && acc.modelData.provider !== "local"; onClicked: root.signIn(acc.modelData.id, false) }
                                ChamferButton { implicitHeight: 28; text: "Sign in with Console"; visible: !acc.st.loggedIn && (acc.modelData.provider || "claude") === "claude"; onClicked: root.signIn(acc.modelData.id, true) }
                                ChamferButton {
                                    implicitHeight: 28; text: "Sign out"; visible: !!acc.st.loggedIn && acc.modelData.provider !== "local"
                                    onClicked: Claude.run(["logout", acc.modelData.id], () => Claude.checkAccount(acc.modelData.id))
                                }
                                ChamferButton { implicitHeight: 28; text: "Server and model…"; visible: acc.modelData.provider === "local"; onClicked: { root.localEdit = acc.modelData.id; Claude.checkAccount(acc.modelData.id); } }
                                ChamferButton { implicitHeight: 28; text: "Good at…"; onClicked: root.goodAtEdit = acc.modelData.id }
                                ChamferButton { implicitHeight: 28; text: "Rename"; onClicked: root.renaming = acc.modelData.id }
                                ChamferButton { implicitHeight: 28; text: "Remove"; onClicked: root.removing = acc.modelData.id }
                            }
                        }
                    }
                }
            }
        }

        // add one
        SectionLabel { text: "Add an account"; Layout.topMargin: 6 }
        RowLayout {
            Layout.fillWidth: true
            Entry { id: newName; Layout.fillWidth: true; placeholder: "Name, e.g. Work, Personal or Art"; onAccepted: addBtn.clicked() }
            ChamferButton {
                id: addBtn; implicitHeight: 32; text: "Add Claude"; primary: newName.text.trim() !== ""
                onClicked: root.add("claude")
            }
            ChamferButton {
                implicitHeight: 32; text: "Add Codex"; enabled: Claude.codexPath !== ""
                onClicked: root.add("codex")
            }
            ChamferButton {
                // one Antigravity sign-in per PC; it helps with art and never leads
                implicitHeight: 32; text: "Add Antigravity"; visible: Claude.agyPath !== ""
                enabled: !Claude.accounts.some(a => a.provider === "antigravity")
                onClicked: root.add("antigravity")
            }
            ChamferButton { implicitHeight: 32; text: "Add local"; onClicked: root.add("local") }
        }
        RowLayout {
            visible: Claude.codexPath === "" && Claude.cliChecked
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                text: root.installMsg !== "" ? root.installMsg : "Codex accounts need OpenAI's Codex CLI. Install it for this user (~/.local/bin/codex)?"
                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
            ChamferButton { implicitHeight: 30; text: "Install Codex"; enabled: !root.installing; onClicked: root.installCodex() }
        }
        RowLayout {
            visible: !Claude.defaultCodexUsed && Claude.codexPath !== ""
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                text: "Already signed in to Codex? Use that sign-in (~/.codex) as an account."
                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
            ChamferButton { implicitHeight: 30; text: "Use it"; onClicked: Claude.run(["account-default", "codex"], () => Claude.reload()) }
        }
        RowLayout {
            visible: !Claude.defaultUsed
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                text: "Already signed in to Claude Code? Use that sign-in (~/.claude) as an account."
                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
            ChamferButton { implicitHeight: 30; text: "Use it"; onClicked: Claude.run(["account-default"], () => Claude.reload()) }
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.Wrap
            text: "\"Sign in\" is for a Claude Pro, Max, Team or Enterprise plan; \"Sign in with Console\" bills an Anthropic Console organization instead."
            color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
        }
    }
}
