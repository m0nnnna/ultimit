// Tray.qml - StatusNotifierItem tray for the bar (bar/TrayItem.qml): a row of TrayIcon.qml.
// Collapses to zero width when empty. In the bottom bar it gets a limited `room`: the first icons that
// fit stay, the others go to TrayUi.overflow, which quick settings shows (TrayItem.qml has the "+N"
// button). Hover tooltip (500 ms) reuses the WindowUi tip.
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import ".."

Row {
    id: root
    property string screenName: ""
    property real room: Infinity      // width for the icons and the "+N" button; Infinity = show them all
    readonly property int cell: 28
    readonly property int moreW: 36   // the "+N" button
    // Count of non-passive icons, recounted from the delegates whenever one is added, removed or
    // changes status. (A single binding over SystemTray.items.values could go stale when apps
    // re-registered their icons, leaving the whole tray hidden with icons still registered.)
    property int shown: 0
    readonly property int fit: shown * cell <= room ? shown : Math.max(0, Math.floor((room - moreW) / cell))
    readonly property int over: shown - fit
    Component.onCompleted: Qt.callLater(recount)   // icons already registered at load emit no change signal
    Component.onDestruction: TrayUi.clearOverflow(root)
    onFitChanged: Qt.callLater(publish)
    onRoomChanged: Qt.callLater(publish)
    function recount() {
        let n = 0;
        for (let i = 0; i < rep.count; i++) { const it = rep.itemAt(i); if (it) it.rank = it.vis ? n++ : -1; }
        shown = n;
        publish();
    }
    function publish() {
        if (room === Infinity) { TrayUi.clearOverflow(root); return; }
        const out = [];
        for (let i = 0; i < rep.count; i++) { const it = rep.itemAt(i); if (it && it.rank >= fit) out.push(it.modelData); }
        TrayUi.setOverflow(root, out);
    }
    visible: shown > 0
    height: parent ? parent.height : Config.barHeight
    spacing: 0

    Repeater {
        id: rep
        model: SystemTray.items
        onItemAdded: Qt.callLater(root.recount)
        onItemRemoved: Qt.callLater(root.recount)
        delegate: TrayIcon {
            id: ent
            required property var modelData
            readonly property bool vis: !!modelData && modelData.status !== Status.Passive
            property int rank: -1      // place among the non-passive ones (recount)
            readonly property bool onBar: vis && rank >= 0 && rank < root.fit
            onVisChanged: Qt.callLater(root.recount)
            item: modelData
            screenName: root.screenName
            visible: onBar
            width: onBar ? root.cell : 0; height: root.height
            onTipWanted: WindowUi.showBarTip(ent.tip, ent.centerX(), root.screenName)
            onTipDone: WindowUi.hideTip()
        }
    }
}
