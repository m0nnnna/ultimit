// FrameVideo.qml - the video inside a PhotoFrame: loops forever, silent until soundOn.
// paused stops decoding (Game Mode, locked screen, a fullscreen window over a silent frame), so a
// frozen frame costs no GPU. Its own file so that a missing QtMultimedia (qml6-module-qtmultimedia)
// only breaks video frames, never the picture ones.
import QtQuick
import QtMultimedia

Item {
    id: v

    property url source
    property bool paused: false
    property bool soundOn: false

    // The video's own size, once the first frame is in (0 until then).
    readonly property real mediaW: out.sourceRect.width > 0 ? out.sourceRect.width : res.width
    readonly property real mediaH: out.sourceRect.height > 0 ? out.sourceRect.height : res.height
    readonly property bool ready: mediaW > 0 && mediaH > 0
    readonly property bool failed: player.error !== MediaPlayer.NoError
    readonly property size res: {
        const r = player.metaData.value(MediaMetaData.Resolution);
        return r && r.width > 0 ? r : Qt.size(0, 0);
    }

    MediaPlayer {
        id: player
        source: v.source
        loops: MediaPlayer.Infinite
        videoOutput: out
        audioOutput: AudioOutput { muted: !v.soundOn }
        onSourceChanged: v.sync()
    }
    VideoOutput {
        id: out
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectFit
    }

    function sync() { if (v.paused) player.pause(); else player.play(); }
    onPausedChanged: sync()
    Component.onCompleted: sync()
}
