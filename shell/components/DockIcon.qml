// DockIcon.qml - one app or window in the bottom bar (Dock.qml). It grows as the pointer comes near,
// squashes while pressed and hops while its app starts. Growing never moves its neighbours: the slot
// keeps its width. Nothing here animates while the pointer is away and no app is starting.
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

    // 0 away .. 1 under the pointer, falling off over two slots
    readonly property real near: {
        if (pointerX < 0 || !Config.motion) return 0;
        const d = Math.abs(pointerX - (x + width / 2)) / (width * 2);
        return d >= 1 ? 0 : (1 + Math.cos(Math.PI * d)) / 2;
    }
    property real grow: 1 + 0.3 * near
    Behavior on grow { enabled: Config.motion; SpringAnimation { spring: 5; damping: 0.42; epsilon: 0.002 } }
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

    Rectangle {   // the active window's plate
        anchors { fill: parent; topMargin: 4; bottomMargin: 9; leftMargin: 2; rightMargin: 2 }
        radius: Theme.vista ? 8 : 0
        color: root.focused ? Theme.selection : Theme.clear(Theme.selection)
        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
        border.width: root.activeFocus ? 1 : 0; border.color: Theme.accent
    }

    Item {
        id: art
        width: root.iconSize; height: root.iconSize
        x: Math.round((root.width - width) / 2)
        y: Math.round((root.height - height) / 2) - 2 - root.hop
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

    Row {   // one mark per window (up to 3); the active app's first mark is a bar
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 4 }
        spacing: 3
        Repeater {
            model: root.open ? Math.max(1, Math.min(3, root.count)) : 0
            Rectangle {
                required property int index
                width: root.focused && index === 0 ? 14 : 4; height: 3
                radius: Theme.vista ? 1.5 : 0
                color: root.focused ? Theme.accent : Theme.dim
                Behavior on width { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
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
