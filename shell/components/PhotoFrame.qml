// PhotoFrame.qml - one photo frame on the desktop (see Frames.qml), drawn inside Wallpaper.
// It shows a picture, a GIF (animated) or a video (FrameVideo.qml: loops silently; a click turns
// its sound on, another click off). GIFs and videos freeze while the desktop must stay quiet:
// Game Mode, a locked screen, or a fullscreen window over this screen (unless its sound is on).
// Unlocked: drag to move, drag the bottom-right corner to resize (the picture keeps its shape).
// Right-click opens the frame menu (lock, change picture, remove) through the desktop
// ContextMenu; double-click opens the picture in IMAGE. A locked frame stays put.
// Moving and resizing stay local until the button is let go, then go to Frames once.
import QtQuick
import ".."

Item {
    id: fr

    required property string frameId
    property string screenName: ""
    readonly property var f: Frames.list.find(o => o.id === fr.frameId) || null
    readonly property bool locked: !!(f && f.locked)
    readonly property string path: f ? f.path : ""
    readonly property string kind: Frames.isVideo(path) ? "video" : (Frames.isAnimated(path) ? "anim" : "still")
    property bool soundOn: false   // videos only; not saved, every frame starts silent
    readonly property bool frozen: Config.gameModeActive || Config.desktopIdle
        || (Config.isCovered(screenName) && !soundOn)

    // What the Loader shows (Image, AnimatedImage or FrameVideo), the same way for all three.
    readonly property var m: media.item
    readonly property bool mediaReady: !!m && (kind === "video" ? m.ready : m.status === Image.Ready && m.implicitWidth > 0)
    readonly property bool mediaFailed: !!m && (kind === "video" ? m.failed : m.status === Image.Error)
    readonly property real mediaW: !mediaReady ? 0 : (kind === "video" ? m.mediaW : m.implicitWidth)
    readonly property real mediaH: !mediaReady ? 0 : (kind === "video" ? m.mediaH : m.implicitHeight)
    onPathChanged: soundOn = false

    readonly property int pad: 8
    // Height over width: the picture's own once it loaded, until then the saved size's.
    readonly property real ratio: mediaReady ? mediaH / mediaW
        : (f && f.h > 0 ? f.h / f.w : 0.75)
    property real liveW: -1                       // while resizing
    property real dx: 0; property real dy: 0      // while moving
    readonly property real picW: liveW >= 0 ? liveW : (f ? f.w : Frames.defaultWidth)
    readonly property real picH: Math.round(picW * ratio)

    visible: f !== null
    width: picW + 2 * pad
    height: picH + 2 * pad
    // Kept on screen, also when the screen got smaller since.
    x: f && parent ? Math.max(0, Math.min(f.x + dx, parent.width - width)) : 0
    y: f && parent ? Math.max(0, Math.min(f.y + dy, parent.height - height)) : 0

    // The picture's shape, once known, is saved with the frame; a new picture's longer side
    // gets the saved width (so a tall one doesn't come out twice as high).
    function settle() {
        if (!f || f.h > 0 || !mediaReady) return;
        const r = mediaH / mediaW;
        const w = Math.max(Frames.minSize, Math.round(r > 1 ? f.w / r : f.w));
        Frames.update(frameId, { w: w, h: Math.round(w * r) });
    }
    onMediaReadyChanged: settle()

    Rectangle {   // the mat
        anchors.fill: parent
        color: Theme.panel
        border.width: 1
        border.color: hover.containsMouse && !fr.locked ? Theme.accent : Theme.lineStrong
        Behavior on border.color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
        Brackets { size: 10; visible: hover.containsMouse || fr.locked }
    }

    Loader {   // only on the frame's own screen (Wallpaper makes one per screen, hides the others)
        id: media
        x: fr.pad; y: fr.pad
        width: fr.picW; height: fr.picH
        active: fr.visible && fr.path !== ""
        sourceComponent: fr.kind === "video" ? videoComp : (fr.kind === "anim" ? animComp : stillComp)
    }
    Component {
        id: stillComp
        Image {
            source: Frames.fileUrl(fr.path)
            sourceSize: Qt.size(1600, 1600)   // fits inside, keeps the shape; plenty for a desktop frame
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true; mipmap: true
        }
    }
    Component {
        id: animComp
        AnimatedImage {
            source: Frames.fileUrl(fr.path)
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
            playing: true
            paused: fr.frozen
        }
    }
    Component {
        id: videoComp
        FrameVideo {
            source: Frames.fileUrl(fr.path)
            paused: fr.frozen
            soundOn: fr.soundOn
        }
    }
    Rectangle {   // a video's sound state: shows on hover, and all the time while the sound is on
        visible: fr.kind === "video" && fr.mediaReady && !Config.gameModeActive && (hover.containsMouse || fr.soundOn)
        x: fr.pad + 6; y: fr.pad + 6
        width: soundTag.implicitWidth + 12; height: soundTag.implicitHeight + 6
        color: Qt.rgba(0, 0, 0, 0.55)
        border.width: 1
        border.color: fr.soundOn ? Theme.accent : Theme.lineStrong
        Text {
            id: soundTag
            anchors.centerIn: parent
            text: fr.soundOn ? "SOUND ON · CLICK TO MUTE" : "MUTED · CLICK FOR SOUND"
            color: fr.soundOn ? Theme.accent : "white"
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.2
        }
    }
    Text {
        visible: fr.mediaFailed
        anchors.centerIn: media
        width: media.width - 16
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WrapAnywhere
        text: (fr.kind === "video" ? "VIDEO MISSING\n" : "PICTURE MISSING\n") + fr.path
        color: Theme.dim
        font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.2
    }

    MouseArea {   // move, menu, open
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: fr.locked ? Qt.ArrowCursor : (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
        property point start
        property bool moved: false
        // A single click on a video turns its sound on/off; it waits out the double-click time,
        // so a double-click only opens the video.
        Timer { id: clickWait; interval: Qt.styleHints.mouseDoubleClickInterval; onTriggered: fr.soundOn = !fr.soundOn }
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton && !moved && fr.kind === "video" && fr.mediaReady) clickWait.restart();
        }
        onPressed: mouse => {
            moved = false;
            if (mouse.button === Qt.RightButton) {
                const p = mapToItem(null, mouse.x, mouse.y);
                Config.openMenu(fr.screenName, p.x, p.y, fr.frameId);
                return;
            }
            start = mapToItem(null, mouse.x, mouse.y);
        }
        onPositionChanged: mouse => {
            if (!pressed || fr.locked || !(pressedButtons & Qt.LeftButton)) return;
            const p = mapToItem(null, mouse.x, mouse.y);
            fr.dx = p.x - start.x; fr.dy = p.y - start.y;
            if (fr.dx !== 0 || fr.dy !== 0) moved = true;
        }
        onReleased: mouse => {
            if (mouse.button !== Qt.LeftButton || (fr.dx === 0 && fr.dy === 0)) return;
            const nx = Math.round(fr.x), ny = Math.round(fr.y);
            fr.dx = 0; fr.dy = 0;
            Frames.update(fr.frameId, { x: nx, y: ny });
        }
        onDoubleClicked: mouse => {
            if (mouse.button !== Qt.LeftButton) return;
            clickWait.stop();
            Frames.openInImage(fr.frameId);
        }
    }

    Item {   // resize grip, bottom-right (its strokes show while the pointer is on the frame)
        visible: !fr.locked
        width: 18; height: 18
        anchors.right: parent.right; anchors.bottom: parent.bottom
        Repeater {   // three accent strokes, rising to the corner
            model: 3
            Rectangle {
                required property int index
                visible: hover.containsMouse || grip.containsMouse || grip.pressed
                width: 2; height: 4 + index * 4
                x: 4 + index * 5; y: 15 - height
                color: Theme.accent
            }
        }
        MouseArea {
            id: grip
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.SizeFDiagCursor
            property point start
            property real startW
            onPressed: mouse => { start = mapToItem(null, mouse.x, mouse.y); startW = fr.picW }
            onPositionChanged: mouse => {
                if (!pressed || !fr.parent) return;
                const p = mapToItem(null, mouse.x, mouse.y);
                // Follow whichever way the pointer went further, keeping the picture's shape.
                const byX = startW + (p.x - start.x), byY = startW + (p.y - start.y) / fr.ratio;
                const maxW = Math.min(fr.parent.width - fr.x, (fr.parent.height - fr.y) / fr.ratio) - 2 * fr.pad;
                fr.liveW = Math.round(Math.max(Frames.minSize, Math.min(Math.max(byX, byY), maxW)));
            }
            onReleased: {
                if (fr.liveW < 0) return;
                const w = fr.liveW;
                Frames.update(fr.frameId, { w: w, h: Math.round(w * fr.ratio) });
                fr.liveW = -1;
            }
        }
    }
}
