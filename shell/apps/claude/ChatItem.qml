// ChatItem.qml - one entry in a CLAUDE chat: your message, Claude's reply (Markdown, selectable),
// a tool Claude ran (click for its output), a note (permission answers, errors), or the head of a
// helper's block (k "helper": who, the task, how it went; click folds the helper's own items away). Images you sent
// show as thumbnails in your message; click one to open it in IMAGE. Right-click asks
// for a menu: menu(x, y, link) in the item, with the link under the pointer if there is one.
import QtQuick
import Quickshell
import "../.."

Item {
    id: root
    property string k: ""               // user | claude | tool | note | helper
    property string by: ""              // a helper's work: that helper's account id
    property bool hidden: false         // folded away inside a helper's block
    property bool collapsed: false      // helper: its block is folded
    signal toggled()
    property string text: ""
    property string name: ""            // tool name
    property string summary: ""         // tool: what it ran on
    property string status: ""          // tool: run | ok | error
    property string out: ""             // tool output
    property string kind: ""            // note: perm | error
    property bool sysinfo: false        // user: the system summary went with it
    property string images: ""          // user: the images that went with it, one path per line
    readonly property var imageList: images === "" ? [] : images.split("\n")
    property bool streaming: false
    property bool open: false
    signal menu(real x, real y, string link)

    // the text the menu acts on: the reply, your message, or a tool's output
    readonly property var textEdit: k === "user" ? userT : k === "claude" ? reply : k === "tool" && open ? outT : null
    function selection() { return textEdit ? textEdit.selectedText : ""; }
    function selectAll() { if (textEdit) textEdit.selectAll(); }

    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: pt => root.menu(pt.position.x, pt.position.y, root.k === "claude" ? reply.hoveredLink : "")
    }

    implicitHeight: hidden ? 0 : k === "user" ? userBox.height : k === "claude" ? reply.implicitHeight
                  : k === "tool" ? toolCol.implicitHeight : k === "helper" ? helperCol.implicitHeight : noteT.implicitHeight + 4
    height: implicitHeight
    visible: !hidden

    // a helper's work sits behind a thin rule
    Rectangle { visible: root.by !== "" && root.k !== "helper"; x: -12; width: 2; height: parent.height; color: Theme.dim; opacity: 0.5 }

    // ---- the head of a helper's block
    Column {
        id: helperCol
        visible: root.k === "helper"
        width: parent.width
        spacing: 4
        Item {
            width: parent.width; height: 24
            Rectangle {
                width: 8; height: 8; anchors.verticalCenter: parent.verticalCenter
                color: root.status === "error" ? Theme.bad : root.status === "ok" ? Theme.ok : Theme.accent
            }
            Text {
                id: helperName
                x: 16; anchors.verticalCenter: parent.verticalCenter
                text: (root.collapsed ? "▸ " : "▾ ") + (root.name + (root.status === "run" ? " is working" : root.status === "error" ? " couldn't finish" : " finished")).toUpperCase()
                color: root.status === "error" ? Theme.bad : Theme.accent
                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.4
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggled() }
        }
        Text {
            x: 16; width: parent.width - 16
            wrapMode: Text.Wrap; maximumLineCount: root.collapsed ? 2 : 8; elide: Text.ElideRight
            text: root.k === "helper" ? root.text : ""
            color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
        }
        Text {
            visible: root.collapsed && root.status === "error" && root.out !== ""
            x: 16; width: parent.width - 16; wrapMode: Text.Wrap
            text: root.k === "helper" ? root.out : ""
            color: Theme.bad; font.family: Theme.mono; font.pixelSize: Theme.type.label
        }
    }

    // ---- you
    Rectangle {
        id: userBox
        visible: root.k === "user"
        anchors.right: parent.right
        width: Math.max(userT.visible ? userT.width : 0, thumbs.visible ? thumbs.width : 0) + 28
        height: (thumbs.visible ? thumbs.height + (userT.visible ? 8 : 0) : 0) + (userT.visible ? userT.implicitHeight : 0)
                + 20 + (root.sysinfo ? 16 : 0)
        color: Theme.field
        Rectangle { anchors.right: parent.right; width: 2; height: parent.height; color: Theme.accent }
        Flow {
            id: thumbs
            visible: root.imageList.length > 0
            x: 12; y: 10
            width: Math.min(root.width * 0.82 - 28, root.imageList.length * 166 - 6)
            spacing: 6
            Repeater {
                model: root.imageList
                Rectangle {
                    required property string modelData
                    width: 160; height: 110
                    color: Theme.press
                    Image {
                        anchors.fill: parent; anchors.margins: 1
                        source: "file://" + parent.modelData
                        fillMode: Image.PreserveAspectFit
                        sourceSize.width: 320; asynchronous: true
                    }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: Quickshell.execDetached([Quickshell.shellPath("bin/ultimit-image"), parent.modelData])
                    }
                }
            }
        }
        TextEdit {
            id: userT
            visible: root.text !== ""
            x: 12; y: thumbs.visible ? thumbs.y + thumbs.height + 8 : 10
            width: Math.min(root.width * 0.82 - 28, measure.implicitWidth + 2)
            readOnly: true; selectByMouse: true; wrapMode: TextEdit.Wrap
            text: root.k === "user" ? root.text : ""
            color: Theme.fg; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
            font.family: Theme.ui; font.pixelSize: Theme.type.body
        }
        Text { id: measure; visible: false; text: userT.text; font: userT.font }
        Text {
            visible: root.sysinfo
            x: 12; anchors.bottom: parent.bottom; anchors.bottomMargin: 6
            text: "+ SYSTEM SUMMARY"
            color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.4
        }
    }

    // ---- Claude
    TextEdit {
        id: reply
        visible: root.k === "claude"
        width: parent.width
        readOnly: true; selectByMouse: true; wrapMode: TextEdit.Wrap
        textFormat: root.streaming ? TextEdit.PlainText : TextEdit.MarkdownText
        text: root.k === "claude" ? root.text : ""
        color: Theme.fg; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
        font.family: Theme.ui; font.pixelSize: Theme.type.body
        onLinkActivated: link => Qt.openUrlExternally(link)
        HoverHandler { cursorShape: reply.hoveredLink !== "" ? Qt.PointingHandCursor : Qt.IBeamCursor }
    }

    // ---- a tool Claude used
    Column {
        id: toolCol
        visible: root.k === "tool"
        width: parent.width
        spacing: 4
        Item {
            width: parent.width; height: 22
            Rectangle {
                width: 6; height: 6; anchors.verticalCenter: parent.verticalCenter
                color: root.status === "error" ? Theme.bad : root.status === "ok" ? Theme.dim : Theme.accent
            }
            Text {
                id: toolName
                x: 14; anchors.verticalCenter: parent.verticalCenter
                text: root.name.toUpperCase()
                color: root.status === "error" ? Theme.bad : Theme.accent
                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.4
            }
            Text {
                x: toolName.x + toolName.implicitWidth + 10; anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x - 10
                elide: Text.ElideMiddle
                text: root.summary.replace(/\n/g, " ⏎ ")
                color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
            }
            MouseArea {
                anchors.fill: parent
                enabled: root.out !== ""
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.open = !root.open
            }
        }
        Rectangle {
            visible: root.open && root.out !== ""
            x: 14; width: parent.width - 14
            height: Math.min(outT.implicitHeight + 16, 260)
            color: Theme.field
            Flickable {
                anchors.fill: parent; anchors.margins: 8
                contentHeight: outT.implicitHeight; clip: true
                boundsBehavior: Flickable.StopAtBounds
                TextEdit {
                    id: outT
                    width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                    text: root.open ? root.out : ""
                    color: root.status === "error" ? Theme.bad : Theme.fg
                    selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                    font.family: Theme.mono; font.pixelSize: Theme.type.label
                }
            }
        }
    }

    // ---- notes
    Text {
        id: noteT
        visible: root.k === "note"
        width: parent.width; wrapMode: Text.Wrap
        text: root.k === "note" ? (root.kind === "error" ? "⚠ " : root.kind === "denied" ? "⊘ " : "") + root.text : ""
        color: root.kind === "error" ? Theme.bad : Theme.dim
        font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 0.6
    }
}
