// VaultKeyPanel.qml - asks before VAULT's virtual security key makes or uses a passkey (the "touch your key"
// step). Overlay with exclusive keyboard focus, so the asking page can't answer it itself. Keys are ignored
// for a moment after it appears, so an Enter typed into something else doesn't say yes.
// Enter = allow, Esc = deny, Up/Down = pick the account when there are several.
import QtQuick
import Quickshell
import Quickshell.Wayland
import "../.."

PanelWindow {
    id: win
    property string screenName: ""
    readonly property bool shown: VaultKey.open && Config.isUiScreen(screenName)
    readonly property bool question: ["create", "get", "select"].indexOf(VaultKey.kind) >= 0
    property bool armed: false
    visible: shown || panel.opacity > 0.01
    mask: shown ? null : noInput
    Region { id: noInput }
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ultimit-vaultkey"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onShownChanged: { armed = false; if (shown) { armTimer.restart(); keys.forceActiveFocus(); } }
    Connections { target: VaultKey; function onPromptChanged() { win.armed = false; armTimer.restart(); } }
    Timer { id: armTimer; interval: 700; onTriggered: win.armed = true }

    function yes() { if (armed) VaultKey.answer(question); }

    Item {
        id: keys
        focus: true
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Escape) VaultKey.answer(false);
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) win.yes();
            else if (e.key === Qt.Key_Up) VaultKey.choice = Math.max(0, VaultKey.choice - 1);
            else if (e.key === Qt.Key_Down) VaultKey.choice = Math.min(VaultKey.accounts.length - 1, VaultKey.choice + 1);
            else return;
            e.accepted = true;
        }
    }

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: win.shown ? 0.35 : 0 }
    MouseArea { anchors.fill: parent }       // nothing behind is clickable while it asks

    readonly property var p: VaultKey.prompt || ({})
    readonly property string site: p.rpId || "this site"

    Rectangle {
        id: panel
        width: 460
        height: col.implicitHeight + 28
        anchors.centerIn: parent
        color: Theme.panel
        border.color: Theme.lineStrong
        opacity: win.shown ? 1 : 0
        ShowBehavior on opacity {}
        scale: win.shown ? 1 : Theme.showScale
        ShowBehavior on scale { hidden: Theme.showScale }

        Rectangle { x: -1; y: -1; width: 14; height: 2; color: Theme.accent }
        Rectangle { x: -1; y: -1; width: 2; height: 14; color: Theme.accent }
        Rectangle { x: parent.width - 13; y: parent.height - 1; width: 14; height: 2; color: Theme.accent }
        Rectangle { x: parent.width - 1; y: parent.height - 13; width: 2; height: 14; color: Theme.accent }

        Column {
            id: col
            x: 16; y: 14; width: parent.width - 32
            spacing: 12

            Item {
                width: parent.width; height: 18
                Rectangle { id: sq; width: 6; height: 6; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                Text {
                    anchors { left: sq.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    text: "VAULT  ·  PASSKEY"; color: Theme.dim
                    font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.2
                }
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap
                text: win.site; color: Theme.accent
                font.family: Theme.ui; font.pixelSize: 17; font.bold: true
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap
                color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13
                text: VaultKey.kind === "create"
                        ? "Save a new passkey in your vault for " + (win.p.userName || win.p.userDisplayName || "this account") + "?"
                    : VaultKey.kind === "get"
                        ? (VaultKey.accounts.length > 1 ? "Sign in with which passkey?" : "Sign in with your saved passkey?")
                    : VaultKey.kind === "select" ? "Use VAULT as the security key?"
                    : VaultKey.kind === "exists" ? "Your vault already has a passkey for this account."
                    : VaultKey.kind === "none" ? "Your vault has no passkey for this site."
                    : ""
            }
            Column {
                visible: VaultKey.kind === "get"
                width: parent.width; spacing: 4
                Repeater {
                    model: VaultKey.accounts
                    delegate: Rectangle {
                        id: acc
                        required property var modelData
                        required property int index
                        readonly property bool cur: VaultKey.choice === index
                        width: parent.width; height: 40
                        color: cur || ah.hovered ? Theme.panel2 : "transparent"
                        border.color: cur ? Theme.accent : Theme.line
                        HoverHandler { id: ah }
                        TapHandler { onTapped: VaultKey.choice = acc.index }
                        Column {
                            anchors { left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            Text { width: parent.width; elide: Text.ElideRight; color: Theme.fg; font.family: Theme.ui; font.pixelSize: 13
                                   text: acc.modelData.userName || acc.modelData.userDisplayName || acc.modelData.name }
                            Text { width: parent.width; elide: Text.ElideRight; color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                   text: acc.modelData.name }
                        }
                    }
                }
            }
            Row {
                anchors.right: parent.right
                spacing: 8
                Repeater {
                    model: win.question ? [["DENY", false], ["ALLOW", true]] : [["OK", false]]
                    delegate: Rectangle {
                        id: btn
                        required property var modelData
                        width: 96; height: 32
                        readonly property bool main: modelData[1] || !win.question
                        color: bh.hovered ? Theme.panel2 : "transparent"
                        border.color: main ? Theme.accent : Theme.line
                        opacity: modelData[1] && !win.armed ? 0.5 : 1
                        HoverHandler { id: bh }
                        TapHandler { onTapped: btn.modelData[1] ? win.yes() : VaultKey.answer(false) }
                        Text { anchors.centerIn: parent; text: btn.modelData[0]; color: btn.main ? Theme.accent : Theme.fg
                               font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.6 }
                    }
                }
            }
        }
    }
}
