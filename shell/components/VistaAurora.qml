// VistaAurora.qml - the Ultimit Vista wallpaper: shaders/aurora.frag over the whole screen.
// Steps at 24 fps (no faster: it is a slow drift) only while `active && animate`; otherwise it
// is drawn once and holds. The pointer lamp eases in and out on the same step.
import QtQuick
import ".."

ShaderEffect {
    id: root

    property bool active: true
    property bool animate: true
    property bool reactPointer: true
    property real rawX: -1           // pointer, set by Wallpaper's HoverHandler (-1 = away)
    property real rawY: -1

    property size res: Qt.size(width, height)
    property real t: 40              // start mid-drift so the first frame is already composed
    property real ptrOn: 0
    property point ptr: Qt.point(-1000, -1000)
    property color bgA: Theme.bg1
    property color bgB: Theme.bg2
    property color c1: Theme.aurora[0]
    property color c2: Theme.aurora[1]
    property color c3: Theme.aurora[2]
    property color hexC: Theme.accent

    fragmentShader: Qt.resolvedUrl("shaders/aurora.frag.qsb")

    Timer {
        interval: 42
        repeat: true
        running: root.active && root.animate
        onTriggered: {
            root.t += 0.042;
            const want = root.reactPointer && root.rawX >= 0 ? 1 : 0;
            root.ptrOn += (want - root.ptrOn) * 0.12;
            if (root.rawX >= 0) {   // the lamp trails the pointer a little, like light under glass
                root.ptr = Qt.point(root.ptr.x < -500 ? root.rawX : root.ptr.x + (root.rawX - root.ptr.x) * 0.25,
                                    root.ptr.y < -500 ? root.rawY : root.ptr.y + (root.rawY - root.ptr.y) * 0.25);
            }
        }
    }
}
