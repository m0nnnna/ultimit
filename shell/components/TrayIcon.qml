// TrayIcon.qml - one StatusNotifierItem icon, in the bar (Tray.qml) or among the ones that did not fit
// there (QuickSettings.qml).
// Left click / Enter = activate, middle = secondary activate, right click / Menu key = the item's
// DBusMenu (TrayMenu overlay, opened next to the bar), wheel = scroll. Icons are shown as provided by
// the app (not tinted: full-colour app icons turn into blobs when forced monochrome).
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.SystemTray
import ".."

Item {
    id: ent
    property var item: null            // SystemTray item; null for a moment while it goes away
    property string screenName: ""
    readonly property string tip: item ? (item.tooltipTitle || item.title || item.id) : ""
    // While it asks for attention an app may name another icon. Many do not, and then Quickshell hands
    // out its "missing" square: keep the usual icon, the marker below says enough.
    readonly property bool alert: item !== null && item !== undefined && item.status === Status.NeedsAttention
    readonly property string given: item ? item.icon : ""
    property string usual: ""
    function keepUsual() { if (!alert) usual = given; }
    onGivenChanged: Qt.callLater(keepUsual)
    onAlertChanged: Qt.callLater(keepUsual)
    Component.onCompleted: keepUsual()
    readonly property string iconSrc: alert && usual !== "" && !/^image:\/\/icon\/./.test(given) ? usual : given
    property bool named: false         // icon on the left with its name beside it (quick settings)
    property bool fromQs: false        // in quick settings: Escape in its menu goes back there
    signal tipWanted()                 // hovered for a while
    signal tipDone()
    signal leaving()                   // about to open the app or a menu: a panel round this icon closes
    function centerX() { return ent.mapToItem(null, ent.width / 2, 0).x; }

    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: ent.tip || "Tray item"
    Accessible.onPressAction: ent.trigger(Qt.LeftButton)
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) { ent.trigger(Qt.LeftButton); event.accepted = true; }
        else if (event.key === Qt.Key_Menu) { ent.trigger(Qt.RightButton); event.accepted = true; }
    }
    // No DBusMenu (Wine apps such as Battle.net): ask the app to draw its own menu (SNI
    // ContextMenu) just under the icon, in global compositor coordinates.
    function appMenu(cx) {
        const scr = Quickshell.screens.find(s => s.name === ent.screenName);
        const sx = scr ? scr.x : 0, sw = scr ? scr.width : 1920;
        TrayUi.openAppMenu(ent.item.id, sx + cx, (scr ? scr.y : 0) + (Config.dock && scr ? scr.height - Config.insetBottom : Config.barHeight), sx, sx + sw);
    }
    function trigger(button) {
        tipTimer.stop(); ent.tipDone();
        const it = ent.item;
        if (!it) return;
        const cx = ent.centerX();
        if (button === Qt.MiddleButton) { it.secondaryActivate(); return; }
        ent.leaving();
        if (button === Qt.RightButton) {
            if (it.hasMenu) TrayUi.openMenu(it, 0, ent.screenName, cx, ent.fromQs);
            else ent.appMenu(cx);
        } else if (it.onlyMenu && it.hasMenu) {
            TrayUi.openMenu(it, 0, ent.screenName, cx, ent.fromQs);
        } else {
            it.activate();
        }
    }

    Rectangle {
        anchors.fill: parent
        color: mouse.pressed ? Theme.press : (mouse.containsMouse ? Theme.hover : Theme.clear(Theme.hover))
        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
    }
    Rectangle {   // keyboard focus ring
        anchors.fill: parent; anchors.margins: 1
        color: "transparent"; border.width: 1; border.color: Theme.accent
        visible: ent.activeFocus
    }
    Item { id: slot; width: ent.named ? height : ent.width; height: ent.height }   // where the icon goes
    Text {
        visible: ent.named
        anchors { left: slot.right; right: parent.right; rightMargin: Theme.space(2); verticalCenter: parent.verticalCenter }
        text: ent.tip || "Tray item"; textFormat: Text.PlainText; elide: Text.ElideRight
        color: Theme.fg; font.family: Theme.ui; font.pixelSize: Theme.type.body
    }
    Image {
        id: img
        anchors.centerIn: slot
        width: Theme.icon.md; height: Theme.icon.md
        source: ent.iconSrc
        sourceSize: Qt.size(Theme.icon.md * 2, Theme.icon.md * 2)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        scale: mouse.pressed ? Theme.pressScale : 1
        Behavior on scale { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
        visible: status === Image.Ready && !ent.tintDark
        onStatusChanged: if (status === Image.Ready && Theme.light) probe.loadImage(ent.iconSrc)
    }
    // On a light skin a white / near-white symbolic icon vanishes: sample it, and when it is
    // mostly light (and not colourful) draw it as a dark silhouette instead.
    property bool tintDark: false
    Canvas {
        id: probe
        width: Theme.icon.md; height: Theme.icon.md; visible: false
        onImageLoaded: requestPaint()
        onPaint: {
            const src = ent.iconSrc;
            if (!Theme.light || !isImageLoaded(src)) { ent.tintDark = false; return; }
            const c = getContext("2d");
            c.clearRect(0, 0, width, height);
            c.drawImage(src, 0, 0, width, height);
            const d = c.getImageData(0, 0, width, height).data;
            let n = 0, lum = 0, sat = 0;
            for (let i = 0; i < d.length; i += 4) {
                if (d[i + 3] < 128) continue;
                n++;
                lum += (d[i] + d[i + 1] + d[i + 2]) / 765;
                sat += (Math.max(d[i], d[i + 1], d[i + 2]) - Math.min(d[i], d[i + 1], d[i + 2])) / 255;
            }
            ent.tintDark = n > 8 && lum / n > 0.8 && sat / n < 0.15;
        }
    }
    Connections { target: Theme; function onLightChanged() { if (Theme.light && img.status === Image.Ready) probe.loadImage(ent.iconSrc); else ent.tintDark = false; } }
    MultiEffect {
        anchors.centerIn: slot
        width: Theme.icon.md; height: Theme.icon.md
        source: img
        visible: ent.tintDark
        colorization: 1.0
        colorizationColor: Theme.fg
        scale: mouse.pressed ? Theme.pressScale : 1
        Behavior on scale { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
    }
    Rectangle {   // fallback when the icon cannot be resolved
        anchors.centerIn: slot
        width: Theme.icon.md; height: Theme.icon.md
        visible: !img.visible
        color: Theme.field
        Text {
            anchors.centerIn: parent
            text: (ent.tip || "?").charAt(0).toUpperCase()
            color: Theme.fg; font.family: Theme.display; font.pixelSize: Theme.type.label
        }
    }
    Rectangle {   // needs-attention marker
        visible: ent.alert
        anchors.right: slot.right; anchors.top: slot.top
        anchors.margins: 4
        width: 5; height: 5; color: Theme.warn
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onEntered: tipTimer.restart()
        onExited: { tipTimer.stop(); ent.tipDone(); }
        onWheel: wheel => { if (ent.item) ent.item.scroll(wheel.angleDelta.y, false); }
        onClicked: mouseEvent => ent.trigger(mouseEvent.button)
    }
    Timer { id: tipTimer; interval: 500; onTriggered: ent.tipWanted() }
}
