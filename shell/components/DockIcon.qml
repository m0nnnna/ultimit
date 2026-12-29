// DockIcon.qml - one app or window in the bottom bar (Dock.qml). It lifts a little as the pointer
// comes near, squashes while pressed and hops while its app starts. That never moves its neighbours:
// the slot keeps its width. Open windows are dim diamonds, the focused app has a plate with a bright
// baseline. Nothing here animates while the pointer is away and no app is starting.
import QtQuick
import ".."

Item {
    id: root
    property string glyph: ""          // built-in apps: Icon.qml name
    property string iconSrc: ""
    property string letter: ""
    property string name: ""
    property string tip: ""
    property string screenName: ""
    property bool open: false
    property bool focused: false
    property bool minimized: false
    property bool missing: false
    property int count: 0
    property int badge: 0
    property real pointerX: -1         // pointer in the parent row's coordinates, -1 = away
    property real iconSize: Math.min(36, width - 12)
    property bool launching: false
    signal clicked()
    signal middleClicked()
    signal rightClicked()

    height: Config.dockHeight
    opacity: missing ? 0.4 : 1
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: root.name
    Accessible.onPressAction: root.clicked()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) { root.clicked(); event.accepted = true; }
        else if (event.key === Qt.Key_Menu) { root.rightClicked(); event.accepted = true; }
    }

    function centerX() { return root.mapToItem(null, root.width / 2, 0).x; }

    // 0 away .. 1 under the pointer, falling off over a slot and a half
    readonly property real near: {
        if (pointerX < 0 || !Config.motion) return 0;
        const d = Math.abs(pointerX - (x + width / 2)) / (width * 1.5);
        return d >= 1 ? 0 : (1 + Math.cos(Math.PI * d)) / 2;
    }
    property real lift: near
    Behavior on lift { enabled: Config.motion; NumberAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }
    readonly property real grow: 1 + 0.1 * lift
    property real squash: m.pressed && Config.motion ? 1 : 0
    Behavior on squash { enabled: Config.motion; SpringAnimation { spring: 6; damping: 0.3; epsilon: 0.005 } }

    // hop while the app starts, until its window is there
    function launchHop() { if (Config.motion && !missing) { launching = true; giveUp.restart(); } }
    onOpenChanged: if (open) launching = false
    Timer { id: giveUp; interval: 5000; onTriggered: root.launching = false }
    property real hop: 0
    SequentialAnimation on hop {
        running: root.launching
        loops: Animation.Infinite
        alwaysRunToEnd: true
        NumberAnimation { to: 12; duration: 260; easing.type: Easing.OutQuad }
        NumberAnimation { to: 0; duration: 260; easing.type: Easing.InQuad }
        PauseAnimation { duration: 120 }
    }

    Rectangle {   // the active window's plate, fainter under the pointer
        id: plate
        anchors { fill: parent; topMargin: 4; bottomMargin: 3; leftMargin: 2; rightMargin: 2 }
        radius: Theme.vista ? 8 : 0
        color: root.focused ? Theme.selection : m.pressed ? Theme.press : m.containsMouse ? Theme.hover : Theme.clear(Theme.hover)
        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }
        border.width: root.activeFocus ? 1 : 0; border.color: Theme.accent
        Rectangle {   // bright baseline: this app has the focus
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
            width: root.focused ? plate.width - (Theme.vista ? 16 : 0) : 0; height: 2
            visible: width > 0
            radius: Theme.vista ? 1 : 0
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }
        }
    }

    Item {
        id: art
        width: root.iconSize; height: root.iconSize
        x: Math.round((root.width - width) / 2)
        y: Math.round((root.height - height) / 2) - 3 - 3 * root.lift - root.hop
        opacity: root.minimized ? 0.55 : 1
        Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.base) } }
        transform: Scale {
            origin.x: art.width / 2; origin.y: art.height
            xScale: root.grow * (1 + 0.07 * root.squash)
            yScale: root.grow * (1 - 0.14 * root.squash)
        }

        Icon {
            visible: root.glyph !== ""
            anchors.centerIn: parent
            name: root.glyph !== "" ? root.glyph : "games"
            size: root.iconSize * 0.8
            color: root.focused ? Theme.accent : Theme.fg
        }
        Image {   // real icon, unframed
            id: img
            anchors.fill: parent
            visible: root.glyph === "" && status === Image.Ready
            source: root.iconSrc
            sourceSize: Qt.size(96, 96)   // sharp when grown
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true; mipmap: true
        }
        IconBadge {
            visible: root.glyph === "" && (root.iconSrc === "" || img.status === Image.Error)
            size: root.iconSize
            letter: root.letter
            active: root.focused
        }
        Rectangle {   // unread count
            visible: root.badge > 0
            anchors { right: parent.right; top: parent.top; rightMargin: -6; topMargin: -4 }
            width: Math.max(16, bt.implicitWidth + 8); height: 16
            radius: Theme.vista ? 8 : 0
            color: Theme.accent
            Text {
                id: bt
                anchors.centerIn: parent
                text: root.badge > 99 ? "99+" : root.badge
                color: Theme.panel
                font.family: Theme.mono; font.pixelSize: 10; font.weight: Font.Bold
            }
        }
    }

    Row {   // one diamond per window (up to 3); a focused app with one window has just the baseline
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 6 }
        spacing: 2
        Repeater {
            model: !root.open || (root.focused && root.count <= 1) ? 0 : Math.max(1, Math.min(3, root.count))
            Item {
                width: 6; height: 6
                Rectangle {
                    anchors.centerIn: parent
                    width: 4; height: 4
                    rotation: Theme.vista ? 0 : 45
                    radius: Theme.vista ? 2 : 0
                    antialiasing: true
                    color: root.focused ? Theme.accent : Theme.dim
                }
            }
        }
    }

    MouseArea {
        id: m
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onEntered: tipTimer.restart()
        onExited: { tipTimer.stop(); WindowUi.hideTip(); }
        onClicked: mouse => {
            tipTimer.stop(); WindowUi.hideTip();
            if (mouse.button === Qt.RightButton) root.rightClicked();
            else if (mouse.button === Qt.MiddleButton) root.middleClicked();
            else root.clicked();
        }
    }
    Timer { id: tipTimer; interval: 350; onTriggered: if (root.tip !== "") WindowUi.showBarTip(root.tip, root.centerX(), root.screenName) }
}
