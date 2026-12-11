// LockFx.qml - the two moments the lock surface itself cannot draw, because it only exists while
// the session is locked: the desktop going dark just before the lock, and the desktop coming back
// just after the unlock. One Overlay-layer window per output, mapped only while it has something
// to show (no timers, nothing painting otherwise; input passes through).
//
//   playLock(done)  0-120 ms an accent line draws out from the screen centre, 100-420 the screen
//                   darkens to black under it (the lock's own animation starts from this frame:
//                   black + the line), then done() engages the lock. The window stays (hold) until
//                   release(), once the lock surfaces are up, or the failsafe.
//   arm()           map the window under the lock (hidden by the compositor's cover) so it is ready.
//   playUnlock()    called as the session unlocks, from the frame the lock surface ended on (black
//                   with the line across the middle): the two black halves retreat from the centre
//                   (700 ms, ease-out cubic), each edge carrying an accent line, uncovering the desktop.
//                   Snow skins (Theme.snow set: Frostbite, Blizzard) swap the halves for a snowflake:
//                   the black stage has a six-armed snowflake-shaped hole that blooms from the centre
//                   (turning 30 degrees, ease-out) until it has opened the whole screen, its outline
//                   carrying the accent colour.
// Reduced motion: none of this runs (the callers skip it).
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import ".."

Scope {
    id: fx

    property string mode: ""          // "" | lock | hold | armed | unlock
    property real t: 0
    property var doneCb: null
    readonly property bool busy: mode === "lock" || mode === "unlock"

    function playLock(done) {
        if (!Config.motion) { if (done) done(); return; }
        doneCb = done;
        mode = "lock"; t = 0;
        seq.stop(); seq.from = 0; seq.to = 430; seq.duration = 430; seq.start();
        failsafe.restart();
    }
    function arm() { if (Config.motion && mode === "") { mode = "armed"; t = 0; failsafe.restart(); } }
    function playUnlock() {
        if (!Config.motion) { hide(); return; }
        mode = "unlock"; t = 0;
        seq.stop(); seq.from = 0; seq.to = 700; seq.duration = 700; seq.start();
        failsafe.restart();
    }
    function release() { if (mode === "hold") hide(); }
    function hide() { seq.stop(); failsafe.stop(); mode = ""; t = 0; doneCb = null; }

    NumberAnimation {
        id: seq; target: fx; property: "t"
        onFinished: {
            if (fx.mode === "lock") {
                fx.mode = "hold";
                const cb = fx.doneCb; fx.doneCb = null;
                if (cb) cb();
            } else if (fx.mode === "unlock") fx.hide();
        }
    }
    // never leave a black window behind, whatever happens to the lock
    Timer { id: failsafe; interval: 6000; onTriggered: fx.hide() }

    // hold: black + line; lock: sweep + darken; unlock: halves retreating
    readonly property real sweep: mode === "lock" ? Anim.out3(Anim.seg(t, 0, 120)) : 1
    readonly property real dark: mode === "lock" ? Anim.out3(Anim.seg(t, 100, 420)) : 1
    readonly property real open: mode === "unlock" ? Anim.out3(Anim.seg(t, 0, 520)) : 0
    readonly property bool snowy: Theme.snow !== ""
    readonly property real edgeOp: mode === "unlock" ? (snowy ? 1 - Anim.seg(t, 0, 180) : 1 - Anim.seg(t, 300, 700)) : 1
    readonly property real bloom: mode === "unlock" ? Anim.out3(Anim.seg(t, 40, 700)) : 0
    readonly property real spinA: bloom * Math.PI / 6       // the flake turns 30 degrees as it opens

    // One arm of the snowflake in its own frame (x along the arm, 0..1; y across it): a trunk with
    // two pairs of side branches, lower side first, ending at the tip. The upper side is its mirror.
    readonly property var armPts: [[.30, -.07], [.42, -.07], [.56, -.22], [.62, -.20], [.50, -.07], [.68, -.07],
                                [.82, -.17], [.87, -.14], [.77, -.05], [.95, -.035], [1, 0]]
    // The whole snowflake as one closed outline (six arms, never self-crossing), radius r around (cx, cy).
    function flake(cx, cy, r, rot) {
        const pts = [], n = armPts.length;
        for (let k = 0; k < 6; k++) {
            const a = rot + k * Math.PI / 3, c = Math.cos(a), sn = Math.sin(a);
            for (let i = 0; i < 2 * n - 1; i++) {
                const q = i < n ? armPts[i] : [armPts[2 * n - 2 - i][0], -armPts[2 * n - 2 - i][1]];
                pts.push(Qt.point(cx + r * (q[0] * c - q[1] * sn), cy + r * (q[0] * sn + q[1] * c)));
            }
        }
        pts.push(pts[0]);
        return pts;
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            id: win
            required property var modelData
            screen: modelData
            visible: fx.mode !== ""
            anchors { left: true; right: true; top: true; bottom: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            mask: Region {}
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "ultimit-lockfx"

            readonly property real half: height / 2
            readonly property real gap: half * fx.open   // each black half has retreated by this much

            Rectangle {   // darkening (lock) / the whole black stage (hold, armed)
                anchors.fill: parent
                color: "#000000"
                opacity: fx.dark
                visible: fx.mode !== "unlock"
            }
            Rectangle {   // top half, retreating up
                x: 0; y: 0; width: parent.width; height: win.half - win.gap
                color: "#000000"
                visible: fx.mode === "unlock" && !fx.snowy
            }
            Rectangle {   // bottom half, retreating down
                x: 0; y: win.half + win.gap; width: parent.width; height: win.half - win.gap
                color: "#000000"
                visible: fx.mode === "unlock" && !fx.snowy
            }
            Shape {   // snow skins: black stage with a snowflake-shaped hole that blooms from the centre
                id: flakeShape
                anchors.fill: parent
                visible: fx.mode === "unlock" && fx.snowy
                // big enough that the flake's inner body (about a third of its radius) clears the corners
                readonly property real rad: Math.hypot(width, height) * 1.75 * fx.bloom + 1
                // only rebuilt per frame while it is shown (not through lock/hold/armed)
                readonly property var outline: visible ? fx.flake(width / 2, height / 2, rad, fx.spinA)
                                                       : fx.flake(width / 2, height / 2, 1, 0)
                ShapePath {
                    fillColor: "#000000"; strokeColor: "transparent"
                    fillRule: ShapePath.OddEvenFill
                    PathPolyline { path: [Qt.point(0, 0), Qt.point(flakeShape.width, 0), Qt.point(flakeShape.width, flakeShape.height), Qt.point(0, flakeShape.height), Qt.point(0, 0)] }
                    PathMove { x: flakeShape.outline[0].x; y: flakeShape.outline[0].y }
                    PathPolyline { path: flakeShape.outline }
                }
                ShapePath {   // the accent outline of the flake, fading out as it opens
                    fillColor: "transparent"; strokeWidth: 2
                    strokeColor: Qt.alpha(Theme.accent, 1 - Anim.seg(fx.t, 250, 700))
                    PathPolyline { path: flakeShape.outline }
                }
            }
            Rectangle {   // accent edge on the top half (and, from the centre line, the lock sweep)
                height: 2; width: parent.width * fx.sweep
                x: (parent.width - width) / 2
                y: win.half - win.gap - 1
                color: Theme.accent
                opacity: fx.edgeOp
                visible: fx.mode !== "" && width > 1
            }
            Rectangle {   // accent edge on the bottom half
                height: 2; width: parent.width
                x: 0; y: win.half + win.gap - 1
                color: Theme.accent
                opacity: fx.edgeOp
                visible: fx.mode === "unlock" && !fx.snowy && win.gap > 1
            }
        }
    }
}
