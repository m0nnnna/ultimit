// CodesView.qml - VAULT's CODES tab: Ente Auth's codes. Signed out of Ente: email + password (and a server for a
// self-hosted Ente); then the email / authenticator code if Ente asks. Signed in: the codes, counting down, with
// copy. vaultd keeps the secrets; this only ever sees the current six-digit codes.
import QtQuick
import QtQuick.Controls
import "../.."
import "../games"

Item {
    id: view

    readonly property var e: Vault.ente
    readonly property bool ready: e.ok === true

    component Para: Text {
        wrapMode: Text.WordWrap
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: 12
    }
    component Secret: GInput {
        input.echoMode: TextInput.Password
        input.passwordCharacter: "•"
    }

    function pretty(code) {
        if (/^[0-9]{6}$/.test(code)) return code.slice(0, 3) + " " + code.slice(3);
        if (/^[0-9]{8}$/.test(code)) return code.slice(0, 4) + " " + code.slice(4);
        return code;
    }
    function ago(t) {
        if (!t) return "not synced yet";
        const s = Math.max(0, Math.round(Date.now() / 1000 - t));
        return s < 60 ? "synced just now" : s < 3600 ? "synced " + Math.round(s / 60) + " min ago"
             : "synced " + Math.round(s / 3600) + " h ago";
    }

    // ---------- not installed ----------
    Para {
        visible: view.ready && view.e.installed === false
        width: Math.min(parent.width, 520)
        font.pixelSize: 13; color: Theme.fg
        text: "Ente's command-line tool isn't installed yet. It comes with the Ultimit update: run the update from SETTINGS, then open VAULT again."
    }

    // ---------- Ente asked for a code ----------
    Column {
        id: codeStep
        visible: Vault.enteToken !== ""
        readonly property bool otp: Vault.enteNeed.indexOf("otp") >= 0
        readonly property bool totp: Vault.enteNeed.indexOf("totp") >= 0
        width: Math.min(parent.width, 420)
        spacing: 10
        onVisibleChanged: if (visible) {
            otpIn.text = ""; totpIn.text = "";
            (otp ? otpIn : totpIn).input.forceActiveFocus();
        }
        GLabel { text: "Ente verification"; strong: true }
        Para { width: parent.width; color: Theme.fg; font.pixelSize: 13; text: Vault.entePrompt }
        GInput { id: otpIn; visible: codeStep.otp; width: parent.width; placeholder: "Code from Ente's email"
            onAccepted: codeStep.totp ? totpIn.input.forceActiveFocus() : goCode.clicked() }
        GInput { id: totpIn; visible: codeStep.totp; width: parent.width; placeholder: "Authenticator code"
            onAccepted: goCode.clicked() }
        Row {
            spacing: 10
            GButton {
                id: goCode
                text: Vault.enteBusy === "code" ? "Checking…" : "Continue"; primary: true
                enabled: Vault.enteBusy === "" && (!codeStep.otp || otpIn.text.trim() !== "")
                         && (!codeStep.totp || totpIn.text.trim() !== "")
                onClicked: Vault.enteCode(otpIn.text.trim(), totpIn.text.trim())
            }
            GButton { text: "Cancel"; enabled: Vault.enteBusy === ""; onClicked: Vault.enteCancel() }
        }
    }

    // ---------- signed out of Ente ----------
    Flickable {
        anchors.fill: parent
        visible: view.ready && view.e.installed !== false && view.e.signedIn !== true && Vault.enteToken === ""
        contentHeight: signForm.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: signForm
            width: Math.min(parent.width, 460)
            spacing: 10
            property bool custom: false
            GLabel { text: "Sign in to Ente Auth"; strong: true }
            Para {
                width: parent.width
                text: "VAULT keeps your Ente Auth codes next to your passwords. They sync from Ente every few minutes and lock with the vault."
            }
            GInput { id: mailIn; width: parent.width; placeholder: "Email"; onAccepted: pwIn.input.forceActiveFocus() }
            Secret { id: pwIn; width: parent.width; placeholder: "Ente password"; onAccepted: signBtn.clicked() }
            GSeg {
                options: [{ id: "ente", label: "Ente's servers" }, { id: "custom", label: "Self-hosted" }]
                current: signForm.custom ? "custom" : "ente"
                onPicked: id => signForm.custom = id === "custom"
            }
            GInput { id: hostIn; visible: signForm.custom; width: parent.width; placeholder: "https://ente.example.com" }
            GButton {
                id: signBtn
                text: Vault.enteBusy === "login" ? "Signing in…" : "Sign in"
                primary: true
                enabled: Vault.enteBusy === "" && mailIn.text.trim() !== "" && pwIn.text !== ""
                         && (!signForm.custom || hostIn.text.trim() !== "")
                onClicked: {
                    Vault.enteLogin(mailIn.text.trim(), pwIn.text, signForm.custom ? hostIn.text.trim() : "");
                    pwIn.text = "";
                }
            }
            Para {
                width: parent.width
                text: "Ente's tool keeps its copy on this PC encrypted with a key that is stored in your Bitwarden vault (a secure note called “Ultimit · Ente Auth key”). Accounts that use a passkey as Ente's second step can't sign in here yet."
            }
            Para {
                visible: (view.e.error || "") !== ""
                width: parent.width
                color: Theme.bad
                text: view.e.error || ""
            }
        }
    }

    // ---------- signed in: the codes ----------
    Item {
        anchors.fill: parent
        visible: view.ready && view.e.signedIn === true && Vault.enteToken === ""

        Item {
            id: bar
            width: parent.width; height: findIn.height
            GInput {
                id: findIn
                width: Math.min(340, parent.width * 0.5)
                placeholder: "Search " + (view.e.count || 0) + " codes"
                onEdited: v => Vault.codeQuery = v
                onEscaped: { text = ""; Vault.codeQuery = ""; }
            }
            Text {
                anchors { left: findIn.right; leftMargin: 14; right: outBtn.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                elide: Text.ElideRight
                text: (view.e.email || "") + (view.e.host ? " · " + view.e.host.replace(/^https:\/\//, "") : "")
                      + " · " + (view.e.syncing ? "syncing…" : view.ago(view.e.lastSync))
                color: Theme.dim; font.family: Theme.ui; font.pixelSize: 12
            }
            GButton { id: outBtn; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: Vault.enteBusy === "logout" ? "Signing out…" : "Sign out of Ente"
                enabled: Vault.enteBusy === ""; onClicked: Vault.enteLogout() }
        }
        Text {
            id: errLine
            anchors.top: bar.bottom; anchors.topMargin: 6
            width: parent.width; height: visible ? implicitHeight : 0
            visible: (view.e.error || "") !== ""
            wrapMode: Text.WordWrap
            text: "Last sync failed: " + (view.e.error || "")
            color: Theme.bad; font.family: Theme.ui; font.pixelSize: 12
        }
        Para {
            anchors.top: errLine.bottom; anchors.topMargin: 14
            visible: Vault.codes.length === 0
            width: parent.width
            text: Vault.codeQuery !== "" ? "No codes match." : view.e.syncing || !view.e.lastSync ? "Fetching your codes from Ente…"
                  : "No codes in Ente Auth yet."
        }
        ListView {
            id: codeList
            anchors { top: errLine.bottom; topMargin: 10; bottom: parent.bottom }
            width: parent.width
            clip: true
            model: Vault.codes
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            delegate: Rectangle {
                id: crow
                required property var modelData
                readonly property var c: modelData
                width: codeList.width - 8
                height: 56
                color: cm.containsMouse ? Theme.hover : "transparent"
                Column {
                    x: 12; anchors.verticalCenter: parent.verticalCenter
                    width: parent.width * 0.45
                    spacing: 2
                    Text {
                        width: parent.width; elide: Text.ElideRight
                        text: crow.c.issuer || crow.c.name
                        color: Theme.fg; font.family: Theme.ui; font.pixelSize: 14
                    }
                    Text {
                        width: parent.width; elide: Text.ElideRight
                        text: crow.c.account || (crow.c.issuer ? crow.c.name : "")
                        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                    }
                }
                Text {
                    anchors { right: timer.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
                    text: crow.c.code !== "" ? view.pretty(crow.c.code) : "unreadable"
                    color: crow.c.code !== "" && crow.c.left <= 5 ? Theme.warn : crow.c.code !== "" ? Theme.fg : Theme.dim
                    font.family: Theme.mono; font.pixelSize: 22; font.letterSpacing: 1
                }
                Item {
                    id: timer
                    anchors { right: copyBtn.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    width: 40; height: 20
                    visible: crow.c.code !== ""
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width; height: 3; color: Theme.line
                        Rectangle {
                            height: parent.height; color: crow.c.left <= 5 ? Theme.warn : Theme.accent
                            width: parent.width * Math.max(0, Math.min(1, crow.c.left / (crow.c.period || 30)))
                        }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: -6
                        text: crow.c.left + " s"
                        color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                    }
                }
                MouseArea { id: cm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: if (crow.c.code !== "") Vault.copyCode(crow.c.id, crow.c.issuer || crow.c.name) }
                GButton {
                    id: copyBtn
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    text: "Copy"; enabled: crow.c.code !== ""
                    onClicked: Vault.copyCode(crow.c.id, crow.c.issuer || crow.c.name)
                }
            }
        }
    }
}
