// VaultFillPanel.qml - the Super+P vault fill popup, centred near the top like a launcher. Overlay-layer,
// full-screen transparent window (clicks outside close it) with exclusive keyboard focus.
// Type to search, Up/Down pick, Enter fills username + password, Shift+Enter also presses Enter,
// Ctrl+U username only, Ctrl+P password only, Ctrl+T authenticator code, Ctrl+R remember on/off, Esc closes.
// Ente Auth codes (rows tagged CODE) show up when searching: Enter types the code, Ctrl+C copies it.
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import "../.."

PanelWindow {
    id: win
    property string screenName: ""
    readonly property bool shown: VaultFill.open && Config.isUiScreen(screenName)
    visible: shown || panel.opacity > 0.01
    mask: shown ? null : noInput
    Region { id: noInput }
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ultimit-vaultfill"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onShownChanged: {
        pw.text = "";
        if (shown) { list.currentIndex = 0; focusTimer.restart(); }
    }
    // the unlock / search fields appear once vaultd answers
    Timer { id: focusTimer; interval: 30; onTriggered: (VaultFill.state === "locked" ? pw : search).forceActiveFocus() }
    Connections { target: VaultFill; function onStateChanged() { if (win.shown) focusTimer.restart(); } }

    readonly property var cur: VaultFill.rows[list.currentIndex] || null

    MouseArea { anchors.fill: parent; onClicked: VaultFill.open = false }

    Rectangle {
        id: panel
        width: 520
        height: col.implicitHeight + 28
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: Math.round(parent.height * 0.18) }
        color: Theme.panel
        border.color: Theme.lineStrong
        opacity: win.shown ? 1 : 0
        ShowBehavior on opacity {}
        scale: win.shown ? 1 : Theme.showScale
        ShowBehavior on scale { hidden: Theme.showScale }
        MouseArea { anchors.fill: parent }   // clicks inside don't close

        Rectangle { x: -1; y: -1; width: 14; height: 2; color: Theme.accent }
        Rectangle { x: -1; y: -1; width: 2; height: 14; color: Theme.accent }
        Rectangle { x: parent.width - 13; y: parent.height - 1; width: 14; height: 2; color: Theme.accent }
        Rectangle { x: parent.width - 1; y: parent.height - 13; width: 2; height: 14; color: Theme.accent }

        Column {
            id: col
            x: 16; y: 14; width: parent.width - 32
            spacing: 10

            Item {
                width: parent.width; height: 18
                Rectangle { id: sq; width: 6; height: 6; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                Text {
                    anchors { left: sq.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    text: "VAULT"; color: Theme.dim
                    font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.2
                }
                Text {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    width: parent.width - 90; horizontalAlignment: Text.AlignRight; elide: Text.ElideMiddle
                    text: VaultFill.app ? "FILL INTO  " + (VaultFill.app).toUpperCase() : "NO WINDOW FOCUSED"
                    color: VaultFill.app ? Theme.accent : Theme.bad
                    font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.6
                }
            }

            // ---- messages: asking / not signed in / error ----
            Text {
                visible: VaultFill.state !== "locked" && VaultFill.state !== "unlocked"
                width: parent.width; wrapMode: Text.WordWrap
                text: VaultFill.state === "" ? "Opening the vault…"
                    : VaultFill.state === "unauthenticated" ? "Sign in to Bitwarden in VAULT first. Press Enter to open it."
                    : VaultFill.error
                color: VaultFill.state === "error" ? Theme.bad : Theme.fg
                font.family: Theme.ui; font.pixelSize: 13
            }

            // ---- locked: master password ----
            Column {
                visible: VaultFill.state === "locked"
                width: parent.width; spacing: 6
                Text { text: "The vault is locked. Master password:"; color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13 }
                Rectangle {
                    width: parent.width; height: 34
                    color: Theme.panel2; border.color: pw.activeFocus ? Theme.accent : Theme.line
                    TextInput {
                        id: pw
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: TextInput.AlignVCenter
                        echoMode: TextInput.Password; passwordCharacter: "•"
                        color: Theme.fg; font.family: Theme.ui; font.pixelSize: 14; clip: true
                        enabled: !VaultFill.busy
                        Keys.onEscapePressed: VaultFill.open = false
                        onAccepted: if (text !== "") { VaultFill.unlock(text); text = ""; }
                    }
                }
                Text {
                    visible: VaultFill.error !== "" || VaultFill.busy
                    text: VaultFill.busy ? "Unlocking…" : VaultFill.error
                    color: VaultFill.busy ? Theme.dim : Theme.bad; font.family: Theme.ui; font.pixelSize: 12
                }
            }

            // ---- unlocked: search + list ----
            Rectangle {
                visible: VaultFill.state === "unlocked"
                width: parent.width; height: 34
                color: Theme.panel2; border.color: search.activeFocus ? Theme.accent : Theme.line
                TextInput {
                    id: search
                    anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: 14; clip: true
                    text: VaultFill.query
                    onTextChanged: { VaultFill.query = text; list.currentIndex = 0; }
                    Text {
                        visible: parent.text === ""; anchors.verticalCenter: parent.verticalCenter
                        text: "Search the vault and Ente codes"; color: Theme.dim; font: parent.font
                    }
                    Keys.onEscapePressed: VaultFill.open = false
                    Keys.onUpPressed: list.decrementCurrentIndex()
                    Keys.onDownPressed: list.incrementCurrentIndex()
                    Keys.onPressed: e => {
                        const ctrl = e.modifiers & Qt.ControlModifier;
                        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                            VaultFill.fill(win.cur, "login", e.modifiers & Qt.ShiftModifier); e.accepted = true;
                        } else if (ctrl && e.key === Qt.Key_U) { VaultFill.fill(win.cur, "username"); e.accepted = true; }
                        else if (ctrl && e.key === Qt.Key_P) { VaultFill.fill(win.cur, "password"); e.accepted = true; }
                        else if (ctrl && e.key === Qt.Key_T) { VaultFill.fill(win.cur, "totp"); e.accepted = true; }
                        else if (ctrl && e.key === Qt.Key_R) { VaultFill.remember = !VaultFill.remember; e.accepted = true; }
                        else if (ctrl && e.key === Qt.Key_C && win.cur && win.cur.kind === "code" && search.selectedText === "") {
                            VaultFill.copyCode(win.cur); e.accepted = true;
                        }
                    }
                }
            }
            Item {
                // Enter on the "sign in first" message opens VAULT
                visible: false
                focus: VaultFill.state === "unauthenticated" && win.shown
                Keys.onReturnPressed: VaultFill.openVault()
                Keys.onEnterPressed: VaultFill.openVault()
                Keys.onEscapePressed: VaultFill.open = false
            }

            Text {
                visible: VaultFill.state === "unlocked" && VaultFill.rows.length === 0
                width: parent.width; wrapMode: Text.WordWrap
                text: VaultFill.query !== "" ? "Nothing in the vault or Ente Auth matches."
                    : "No saved login looks like this app yet. Search for it, and it is remembered for next time."
                color: Theme.dim; font.family: Theme.ui; font.pixelSize: 12
            }

            ListView {
                id: list
                visible: VaultFill.state === "unlocked" && count > 0
                width: parent.width
                height: Math.min(contentHeight, 6 * 48)
                clip: true; spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: VaultFill.rows
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool cur: ListView.isCurrentItem
                    width: ListView.view.width - 6; height: 44
                    color: cur || rh.hovered ? Theme.panel2 : "transparent"
                    border.color: cur ? Theme.accent : Theme.line
                    HoverHandler { id: rh; onHoveredChanged: if (hovered) list.currentIndex = row.index }
                    TapHandler { onTapped: VaultFill.fill(row.modelData, "login") }
                    Column {
                        anchors { left: parent.left; leftMargin: 12; right: tags.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.name; color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13 }
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: row.modelData.username || (row.modelData.uris[0] || "")
                            color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                        }
                    }
                    Row {
                        id: tags
                        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        Repeater {
                            model: [row.modelData.kind === "code" ? "CODE" : "",
                                    row.modelData.mapped ? "THIS APP" : "", row.modelData.hasTotp ? "2FA" : "",
                                    row.modelData.passkeys > 0 ? "PASSKEY" : ""].filter(t => t !== "")
                            delegate: Text {
                                required property var modelData
                                text: modelData; color: modelData === "THIS APP" || modelData === "CODE" ? Theme.accent : Theme.dim
                                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.2
                            }
                        }
                    }
                }
            }

            Text {
                visible: VaultFill.state === "unlocked"
                width: parent.width; wrapMode: Text.WordWrap
                text: "ENTER FILL  ·  SHIFT+ENTER FILL + SUBMIT  ·  CTRL+U/P/T USER/PASS/CODE  ·  CTRL+C COPY CODE  ·  CTRL+R REMEMBER: "
                      + (VaultFill.remember && VaultFill.app ? "ON" : "OFF")
                color: Theme.dim; opacity: 0.75
                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.3
            }
        }
    }
}
