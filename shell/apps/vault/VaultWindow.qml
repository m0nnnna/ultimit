// VaultWindow.qml - the VAULT window: Bitwarden on the desktop. Signed out: pick the server (bitwarden.com US / EU
// or self-hosted) and sign in. Locked: master password. Unlocked: search on the left, the chosen entry on the right
// with copy buttons (passwords and codes are wiped from the clipboard after a while). CODES: Ente Auth's codes,
// once signed in to Ente (its key lives in Bitwarden, so they lock with the vault).
import QtQuick
import QtQuick.Controls
import Quickshell
import "../.."
import "../games"

FloatingWindow {
    id: win
    title: "VAULT"
    visible: Vault.open
    implicitWidth: 920
    implicitHeight: 640
    minimumSize: Qt.size(640, 440)
    color: "transparent"

    onVisibleChanged: if (visible !== Vault.open) Vault.open = visible
    Component.onCompleted: Vault.refresh()

    // the server choice on the sign-in form
    property string serverPick: Vault.st.server || "us"
    Connections {
        target: Vault
        function onStChanged() { win.serverPick = Vault.st.server || "us"; }
    }

    component Para: Text {
        wrapMode: Text.WordWrap
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: 12
    }
        component Field: Column {
            id: fld
            property string label: ""
            property string value: ""
            property bool mono: false
            default property alias actions: acts.data
            width: parent ? parent.width : 0
            spacing: 4
            visible: value !== ""
            GLabel { text: fld.label }
            Item {
                width: parent.width
                height: Math.max(vt.implicitHeight, acts.implicitHeight)
                Text {
                    id: vt
                    width: parent.width - acts.width - 12
                    anchors.verticalCenter: parent.verticalCenter
                    wrapMode: Text.WrapAnywhere
                    text: fld.value
                    color: Theme.fg; font.family: fld.mono ? Theme.mono : Theme.ui; font.pixelSize: 14
                }
                Row { id: acts; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 8 }
            }
        }
    component Secret: GInput {
        input.echoMode: TextInput.Password
        input.passwordCharacter: "•"
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.panel

        // ---------------- header ----------------
        Item {
            id: header
            x: 20; y: 10
            width: parent.width - 40
            height: 36
            Row {
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                spacing: 10
                GLabel { anchors.verticalCenter: parent.verticalCenter; text: "Bitwarden" }
                GSeg {
                    visible: Vault.unlocked
                    anchors.verticalCenter: parent.verticalCenter
                    options: [{ id: "logins", label: "Logins" }, { id: "codes", label: "Codes" }]
                    current: Vault.tab
                    onPicked: id => Vault.tab = id
                }
                GChip {
                    visible: Vault.loaded && Vault.state !== ""
                    text: Vault.unlocked ? "● Unlocked" : Vault.state === "locked" ? "Locked" : "Signed out"
                    tone: Vault.unlocked ? Theme.ok : Theme.dim
                }
                GChip {
                    visible: (Vault.st.email || "") !== ""
                    text: Vault.st.email + " · " + (Vault.st.server === "eu" ? "EU" : Vault.st.server === "us" ? "US"
                          : (Vault.st.serverUrl || "").replace(/^https:\/\//, ""))
                    tone: Theme.dim
                }
            }
            Row {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: 10
                visible: Vault.unlocked
                GButton {
                    readonly property bool codes: Vault.tab === "codes"
                    visible: !codes || Vault.ente.signedIn === true
                    text: (codes ? Vault.ente.syncing : Vault.st.syncing) ? "Syncing…" : "Sync"
                    enabled: !(codes ? Vault.ente.syncing : Vault.st.syncing)
                    onClicked: codes ? Vault.enteSync() : Vault.sync()
                }
                GButton { text: "Lock"; primary: true; onClicked: Vault.lock() }
            }
            Row {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: 10
                visible: Vault.state === "locked" && Vault.codeToken === ""
                GButton { text: "Sign out"; enabled: Vault.busy === ""; onClicked: Vault.logout() }
            }
        }

        Text {
            id: noteLine
            x: 20; anchors.top: header.bottom; anchors.topMargin: 6
            width: parent.width - 40
            height: Vault.note !== "" ? 16 : 0
            visible: Vault.note !== ""
            elide: Text.ElideRight
            text: Vault.note
            color: Vault.noteKind === "error" ? Theme.bad : Theme.dim
            font.family: Theme.ui; font.pixelSize: 12
        }

        Item {
            id: bodyArea
            x: 20
            anchors.top: noteLine.bottom; anchors.topMargin: 12
            anchors.bottom: parent.bottom; anchors.bottomMargin: 16
            width: parent.width - 40

            // ---------- not installed ----------
            Para {
                visible: Vault.loaded && !Vault.installed
                width: Math.min(parent.width, 520)
                font.pixelSize: 13; color: Theme.fg
                text: "Bitwarden's command-line tool isn't installed yet. It comes with the Ultimit update: run the update from SETTINGS, then open VAULT again."
            }

            // ---------- two-step / new-device code ----------
            Column {
                id: codeForm
                visible: Vault.codeToken !== ""
                width: Math.min(parent.width, 420)
                spacing: 10
                onVisibleChanged: if (visible) { codeIn.text = ""; codeIn.input.forceActiveFocus(); }
                GLabel { text: "Verification"; strong: true }
                Para { width: parent.width; color: Theme.fg; font.pixelSize: 13; text: Vault.codePrompt }
                GInput { id: codeIn; width: parent.width; placeholder: "Code"; onAccepted: if (text !== "") Vault.sendCode(text) }
                Row {
                    spacing: 10
                    GButton { text: Vault.busy === "code" ? "Checking…" : "Continue"; primary: true
                        enabled: Vault.busy === "" && codeIn.text !== ""; onClicked: Vault.sendCode(codeIn.text) }
                    GButton { text: "Cancel"; enabled: Vault.busy === ""; onClicked: Vault.cancelCode() }
                }
            }

            // ---------- signed out: server + sign in ----------
            Flickable {
                anchors.fill: parent
                visible: Vault.loaded && Vault.installed && Vault.state === "unauthenticated" && Vault.codeToken === ""
                contentHeight: loginForm.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Column {
                    id: loginForm
                    width: Math.min(parent.width, 460)
                    spacing: 10
                    property bool apiKey: false
                    property string method: "0"

                    GLabel { text: "Server"; strong: true }
                    GSeg {
                        options: [{ id: "us", label: "bitwarden.com (US)" }, { id: "eu", label: "bitwarden.eu (EU)" },
                                  { id: "custom", label: "Self-hosted" }]
                        current: win.serverPick
                        onPicked: id => {
                            win.serverPick = id;
                            if (id !== "custom" && id !== Vault.st.server) Vault.setServer(id);
                        }
                    }
                    Row {
                        visible: win.serverPick === "custom"
                        width: parent.width
                        spacing: 10
                        GInput {
                            id: urlIn
                            width: parent.width - setUrl.width - 10
                            placeholder: "https://vault.example.com"
                            value: Vault.st.server === "custom" ? (Vault.st.serverUrl || "") : ""
                            onAccepted: setUrl.clicked()
                        }
                        GButton { id: setUrl; text: "Use"; enabled: Vault.busy === "" && urlIn.text.trim() !== ""
                            onClicked: Vault.setServer(urlIn.text.trim()) }
                    }
                    Para {
                        visible: win.serverPick === "custom"
                        width: parent.width
                        text: "Your own Bitwarden or Vaultwarden server. It has to use https."
                    }

                    Item { width: 1; height: 6 }
                    GLabel { text: "Sign in"; strong: true }
                    GSeg {
                        options: [{ id: "password", label: "Email + password" }, { id: "apikey", label: "API key" }]
                        current: loginForm.apiKey ? "apikey" : "password"
                        onPicked: id => loginForm.apiKey = id === "apikey"
                    }
                    GInput { id: emailIn; visible: !loginForm.apiKey; width: parent.width; placeholder: "Email"
                        onAccepted: passIn.input.forceActiveFocus() }
                    Secret { id: passIn; visible: !loginForm.apiKey; width: parent.width; placeholder: "Master password"
                        onAccepted: signIn.clicked() }
                    Column {
                        visible: !loginForm.apiKey
                        width: parent.width
                        spacing: 6
                        Para { width: parent.width; text: "If your account uses two-step login, which method should Bitwarden ask for?" }
                        GSeg {
                            options: [{ id: "0", label: "Authenticator app" }, { id: "1", label: "Email code" }, { id: "3", label: "YubiKey" }]
                            current: loginForm.method
                            onPicked: id => loginForm.method = id
                        }
                    }
                    GInput { id: cidIn; visible: loginForm.apiKey; width: parent.width; placeholder: "client_id (user.…)" }
                    Secret { id: csecIn; visible: loginForm.apiKey; width: parent.width; placeholder: "client_secret"
                        onAccepted: signIn.clicked() }
                    Para {
                        visible: loginForm.apiKey
                        width: parent.width
                        text: "From the web vault: Settings → Security → Keys → View API key. Useful when a new-device check or SSO gets in the way. You'll unlock with your master password next."
                    }
                    GButton {
                        id: signIn
                        text: Vault.busy === "login" ? "Signing in…" : "Sign in"
                        primary: true
                        enabled: Vault.busy === "" && (win.serverPick !== "custom" || Vault.st.server === "custom")
                                 && (loginForm.apiKey ? cidIn.text.trim() !== "" && csecIn.text.trim() !== ""
                                                      : emailIn.text.trim() !== "" && passIn.text !== "")
                        onClicked: {
                            if (loginForm.apiKey) { Vault.loginApiKey(cidIn.text.trim(), csecIn.text.trim()); csecIn.text = ""; }
                            else { Vault.login(emailIn.text.trim(), passIn.text, loginForm.method); passIn.text = ""; }
                        }
                    }
                    Para {
                        width: parent.width
                        text: "Your vault is decrypted only in memory on this PC and locks itself when the screen locks or after a while unused. Bitwarden itself only ever sees it encrypted."
                    }
                }
            }

            // ---------- locked ----------
            Column {
                visible: Vault.loaded && Vault.installed && Vault.state === "locked" && Vault.codeToken === ""
                width: Math.min(parent.width, 420)
                spacing: 10
                onVisibleChanged: if (visible) unlockIn.input.forceActiveFocus()
                GLabel { text: "Unlock"; strong: true }
                Secret { id: unlockIn; width: parent.width; placeholder: "Master password"; onAccepted: unlockBtn.clicked() }
                GButton {
                    id: unlockBtn
                    text: Vault.busy === "unlock" ? "Unlocking…" : "Unlock"
                    primary: true
                    enabled: Vault.busy === "" && unlockIn.text !== ""
                    onClicked: { Vault.unlock(unlockIn.text); unlockIn.text = ""; }
                }
            }

            // ---------- unlocked: list + detail ----------
            Item {
                anchors.fill: parent
                visible: Vault.unlocked && Vault.tab === "logins"

                Column {
                    id: leftPane
                    width: Math.min(340, parent.width * 0.42)
                    height: parent.height
                    spacing: 8
                    GInput {
                        id: searchIn
                        width: parent.width
                        placeholder: "Search " + (Vault.st.count || 0) + " entries"
                        onEdited: v => Vault.query = v
                        onEscaped: { text = ""; Vault.query = ""; }
                        Component.onCompleted: input.forceActiveFocus()
                    }
                    ListView {
                        id: list
                        width: parent.width
                        height: parent.height - searchIn.height - 8
                        clip: true
                        model: Vault.items
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                        delegate: Rectangle {
                            id: row
                            required property var modelData
                            readonly property bool on: Vault.selectedId === modelData.id
                            width: list.width - 8
                            height: 44
                            color: on ? Theme.selection : rm.containsMouse ? Theme.hover : "transparent"
                            Rectangle { width: 2; height: parent.height; color: Theme.accent; visible: row.on }
                            Column {
                                x: 12; anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 24
                                spacing: 2
                                Text {
                                    width: parent.width; elide: Text.ElideRight
                                    text: (row.modelData.favorite ? "★ " : "") + row.modelData.name
                                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13
                                }
                                Text {
                                    width: parent.width; elide: Text.ElideRight
                                    text: row.modelData.username !== "" ? row.modelData.username
                                          : row.modelData.uris.length > 0 ? row.modelData.uris[0] : row.modelData.type
                                    color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                }
                            }
                            Text {
                                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                visible: row.modelData.passkeys > 0
                                text: "PASSKEY"
                                color: Theme.accent; font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.4
                            }
                            MouseArea { id: rm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: Vault.select(row.modelData.id) }
                        }
                    }
                }

                Rectangle { x: leftPane.width + 12; width: 1; height: parent.height; color: Theme.line }

                Flickable {
                    id: detailPane
                    x: leftPane.width + 28
                    width: parent.width - x
                    height: parent.height
                    contentHeight: det.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    Para {
                        visible: Vault.detail === null
                        width: parent.width - 12
                        text: Vault.items.length === 0 && Vault.query === "" ? "Your vault is empty, or still loading."
                              : "Pick an entry to see it. Press Super+P in any app to fill a login there."
                    }

                    Column {
                        id: det
                        visible: Vault.detail !== null
                        width: parent.width - 12
                        spacing: 14
                        readonly property var d: Vault.detail || ({})

                        Text {
                            width: parent.width; wrapMode: Text.WordWrap
                            text: det.d.name || ""
                            color: Theme.fg; font.family: Theme.ui; font.pixelSize: 18; font.weight: Font.DemiBold
                        }
                        Text {
                            visible: (det.d.folder || "") !== ""
                            text: "Folder: " + det.d.folder
                            color: Theme.dim; font.family: Theme.ui; font.pixelSize: 12
                        }

                        Field {
                            label: "Username"
                            value: det.d.username || ""
                            GButton { text: "Copy"; onClicked: Vault.copy("username", "Username") }
                        }
                        Field {
                            label: "Password"
                            value: det.d.password ? (Vault.reveal ? det.d.password : "••••••••••••") : ""
                            mono: Vault.reveal
                            GButton { text: Vault.reveal ? "Hide" : "Show"; onClicked: Vault.reveal = !Vault.reveal }
                            GButton { text: "Copy"; primary: true; onClicked: Vault.copy("password", "Password") }
                        }
                        Field {
                            label: det.d.totp ? "Authenticator code · " + det.d.totp.left + " s" : ""
                            value: det.d.totp ? det.d.totp.code : ""
                            mono: true
                            GButton { text: "Copy"; onClicked: Vault.copy("totp", "Code") }
                        }
                        Column {
                            visible: (det.d.uris || []).length > 0
                            width: parent.width
                            spacing: 4
                            GLabel { text: "Websites" }
                            Repeater {
                                model: det.d.uris || []
                                delegate: Text {
                                    required property string modelData
                                    width: det.width; elide: Text.ElideRight
                                    text: modelData
                                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13
                                }
                            }
                        }
                        Column {
                            visible: (det.d.passkeyList || []).length > 0
                            width: parent.width
                            spacing: 4
                            GLabel { text: "Passkeys" }
                            Repeater {
                                model: det.d.passkeyList || []
                                delegate: Text {
                                    required property var modelData
                                    text: modelData.rpId + (modelData.userName ? " · " + modelData.userName : "")
                                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13
                                }
                            }
                        }
                        Column {
                            id: mapCol
                            readonly property var mine: Vault.mappings.filter(m => m.id === Vault.selectedId)
                            visible: mine.length > 0
                            width: parent.width
                            spacing: 4
                            GLabel { text: "Super+P offers this first in" }
                            Repeater {
                                model: mapCol.mine
                                delegate: Item {
                                    required property var modelData
                                    width: det.width; height: 30
                                    Text {
                                        anchors { left: parent.left; right: rmMap.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                                        elide: Text.ElideRight
                                        text: modelData.app + (modelData.title ? " · windows titled “" + modelData.title + "”" : "")
                                        color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13
                                    }
                                    GButton { id: rmMap; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                        text: "Forget"; onClicked: Vault.unmap(modelData) }
                                }
                            }
                        }
                        Repeater {
                            model: det.d.fields || []
                            delegate: Field {
                                required property var modelData
                                label: modelData.name
                                value: modelData.hidden && !Vault.reveal ? "••••••" : (modelData.value || " ")
                            }
                        }
                        Column {
                            visible: (det.d.notes || "") !== ""
                            width: parent.width
                            spacing: 4
                            GLabel { text: "Notes" }
                            TextEdit {
                                width: det.width
                                readOnly: true; selectByMouse: true
                                wrapMode: Text.Wrap
                                text: det.d.notes || ""
                                color: Theme.fg; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                                font.family: Theme.ui; font.pixelSize: 13
                            }
                        }
                    }
                }
            }

            // ---------- unlocked: CODES (Ente Auth) ----------
            CodesView {
                anchors.fill: parent
                visible: Vault.unlocked && Vault.tab === "codes"
            }
        }
    }
}
