// Wordmark.qml - "[ ULTIMIT ]" with dim brackets and the OS caption (bottom-right).
import QtQuick
import QtQuick.Window
import ".."

Column {
    id: root
    spacing: 2

    // A window is on this output: the wordmark drops to a whisper instead of peeking out from
    // behind it as half a word ("MIT ]"). Set by Wallpaper.qml.
    property bool dimmed: false
    opacity: dimmed ? 0.15 : 1
    Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.slow); easing.type: Theme.easeSlow } }

    // clamp(28px, 4.2vw, 54px) in the mockup
    readonly property real wordSize: Math.max(28, Math.min(54, (Window.width || 1280) * 0.042))

    // Brackets use the UI face, the word uses Michroma: line their baselines up.
    FontMetrics { id: wordFm; font.family: "Michroma"; font.pixelSize: root.wordSize }
    FontMetrics { id: brFm; font.family: Theme.ui; font.pixelSize: root.wordSize }
    readonly property real brShift: wordFm.ascent - brFm.ascent

    Row {
        anchors.right: parent.right
        spacing: wordSize * 0.14 * 0.6
        Text {
            text: "["
            color: Theme.dim
            topPadding: Math.max(0, root.brShift)
            bottomPadding: Math.max(0, -root.brShift)
            font.family: Theme.ui; font.pixelSize: root.wordSize
            font.letterSpacing: root.wordSize * 0.14
        }
        Text {
            text: "ULTIMIT"
            color: Theme.fg
            font.family: "Michroma"; font.pixelSize: root.wordSize   // always the HUD face, whatever the font set
            font.letterSpacing: root.wordSize * 0.14
        }
        Text {
            text: "]"
            color: Theme.dim
            topPadding: Math.max(0, root.brShift)
            bottomPadding: Math.max(0, -root.brShift)
            font.family: Theme.ui; font.pixelSize: root.wordSize
            font.letterSpacing: root.wordSize * 0.14
        }
    }
    Text {
        anchors.right: parent.right
        text: "OPERATING SYSTEM · " + Theme.skinLabel
        color: Theme.dim
        font.family: Theme.mono; font.pixelSize: Theme.type.label
        font.letterSpacing: 5   // .5em
    }
}
