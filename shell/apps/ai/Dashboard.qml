// Dashboard.qml - the AI app's front page: every chat that is open or working, the three providers
// with their accounts and limits, and the latest chats across all projects.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../.."
import "../accessory"

Flickable {
    id: root
    property var host: null             // the window (ClaudeWindow)
    property var recent: []             // [{ project, projectName, meta }]

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}

    // open chats worth showing: saved ones, and new ones with something in them
    readonly property var open: Claude.live.filter(c => c.chatId !== "" || c.working)
    readonly property var providers: [
        { key: "claude", name: "Claude", cli: "Claude Code", path: Claude.cliPath, version: Claude.cliVersion },
        { key: "codex", name: "ChatGPT", cli: "Codex", path: Claude.codexPath, version: Claude.codexVersion },
        { key: "antigravity", name: "Gemini", cli: "Antigravity", path: Claude.agyPath, version: Claude.agyVersion },
        { key: "local", name: "Local models", cli: "Claude Code", path: Claude.cliPath, version: Claude.cliVersion }
    ]

    function accountsOf(kind) { return Claude.accounts.filter(a => (a.provider || "claude") === kind); }
    function projectName(id) { const p = Claude.project(id); return p ? p.name : ""; }
    function reload() { Claude.run(["recent"], o => root.recent = o.chats || []); }
    Component.onCompleted: { reload(); Claude.loadUsage(); }
    Connections { target: Claude; function onListChanged() { root.reload(); } }

    component Line: Text {
        color: Theme.dim
        font.family: Theme.ui
        font.pixelSize: Theme.type.label
        elide: Text.ElideRight
        textFormat: Text.PlainText
    }
    component Card: Rectangle {
        default property alias content: inner.data
        color: Theme.panel
        border.color: Theme.line
        border.width: 1
        implicitHeight: inner.implicitHeight + 24
        ColumnLayout {
            id: inner
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
            spacing: 6
        }
    }

    ColumnLayout {
        id: col
        x: 24
        y: 24
        width: root.width - 48
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Text {
                Layout.fillWidth: true
                text: "Dashboard"
                color: Theme.fg
                font.family: Theme.display
                font.pixelSize: Theme.type.body * 2
            }
            ChamferButton {
                text: "New chat"
                primary: true
                onClicked: root.host.selectProject(root.host.projectId)
            }
            ChamferButton {
                text: "Troubleshoot this PC"
                onClicked: root.host.selectProject("system")
            }
        }

        SectionLabel { text: "Open and working" }
        Line {
            visible: root.open.length === 0
            text: "Nothing open. Chats keep working here when you switch away or close the window."
        }
        Repeater {
            model: root.open
            Card {
                id: row
                required property var modelData
                Layout.fillWidth: true
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Line {
                            Layout.fillWidth: true
                            text: row.modelData.title || "New chat"
                            color: Theme.fg
                            font.pixelSize: Theme.type.body
                        }
                        Line {
                            Layout.fillWidth: true
                            text: [root.projectName(row.modelData.projectId),
                                   Claude.accountName((row.modelData.meta && row.modelData.meta.account) || row.modelData.account),
                                   row.modelData.tasks.length > 0 ? row.modelData.tasks.length + " background agents" : "",
                                   row.modelData.helpersBusy.length > 0 ? row.modelData.helpersBusy.length + " helpers working" : "",
                                   row.modelData.statusText].filter(s => !!s).join(" · ")
                        }
                    }
                    Line {
                        text: row.modelData.activity
                        color: row.modelData.activity === "needs you" ? Theme.warn : Theme.accent
                    }
                    ChamferButton {
                        visible: row.modelData.working
                        text: "Stop"
                        implicitHeight: 30
                        onClicked: row.modelData.stop()
                    }
                    ChamferButton {
                        text: "Open"
                        implicitHeight: 30
                        // an unsaved chat has no id to jump to until its first reply is under way
                        visible: row.modelData.chatId !== ""
                        onClicked: root.host.jumpTo(row.modelData.projectId, row.modelData.chatId)
                    }
                }
            }
        }

        SectionLabel { text: "Providers" }
        GridLayout {
            Layout.fillWidth: true
            columns: col.width > 1100 ? 4 : col.width > 560 ? 2 : 1
            columnSpacing: 12
            rowSpacing: 12
            Repeater {
                model: root.providers
                Card {
                    id: card
                    required property var modelData
                    readonly property var mine: root.accountsOf(modelData.key)
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    Line { text: card.modelData.name; color: Theme.fg; font.pixelSize: Theme.type.body }
                    Line {
                        Layout.fillWidth: true
                        text: card.modelData.path ? card.modelData.cli + " " + card.modelData.version
                                                  : card.modelData.cli + " is not installed"
                        color: card.modelData.path ? Theme.dim : Theme.warn
                    }
                    Line { visible: card.mine.length === 0; text: "No account added yet" }
                    Repeater {
                        model: card.mine
                        ColumnLayout {
                            id: acc
                            required property var modelData
                            readonly property var st: Claude.status[modelData.id] || null
                            Layout.fillWidth: true
                            spacing: 4
                            RowLayout {
                                Layout.fillWidth: true
                                Line { Layout.fillWidth: true; text: acc.modelData.name; color: Theme.fg }
                                Line {
                                    text: !acc.st || acc.st.checking ? "checking" : acc.modelData.provider === "local" ? (acc.st.loggedIn ? acc.modelData.model : "not reachable")
                                          : acc.st.loggedIn ? "signed in" : "signed out"
                                    color: !acc.st || acc.st.checking ? Theme.dim : acc.st.loggedIn ? Theme.ok : Theme.warn
                                }
                            }
                            UsageMeters { Layout.fillWidth: true; usage: Claude.usage[acc.modelData.id] || null }
                            SmallLink {
                                visible: !!card.modelData.path
                                text: "New chat with this account"
                                onClicked: root.host.newChatOn(acc.modelData.id)
                            }
                        }
                    }
                    SmallLink { text: "Manage accounts"; onClicked: root.host.overlay = "accounts" }
                }
            }
        }

        SectionLabel { text: "Recent chats" }
        Line { visible: root.recent.length === 0; text: "No chats yet" }
        Repeater {
            model: root.recent
            SideRow {
                required property var modelData
                Layout.fillWidth: true
                Layout.preferredHeight: 48
                text: modelData.meta.title || "New chat"
                sub: modelData.projectName
                actions: false
                onClicked: root.host.jumpTo(modelData.project, modelData.meta.id)
            }
        }
    }
}
