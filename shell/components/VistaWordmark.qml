// VistaWordmark.qml - "ULTIMIT" for Ultimit Vista: the Michroma word lit from within, a glow in
// the accent behind it, and its reflection on a glass floor beneath (fading out downward).
// Bottom-right of the desktop like the regular Wordmark; whispers when a window is on screen.
import QtQuick
import QtQuick.Effects
import QtQuick.Window
import ".."

Item {
    id: root

    property bool dimmed: false
    opacity: dimmed ? 0.18 : 1
    Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.slow); easing.type: Theme.easeSlow } }

    readonly property real wordSize: Math.max(30, Math.min(58, (Window.width || 1280) * 0.044))
    implicitWidth: word.width
    // the reflection overlaps the word's padding and is mostly faded: count only what shows
    implicitHeight: word.height + reflection.height * 0.62

    Item {   // the word with its glow; drawn once into a texture, used twice
        id: word
        width: wordRow.implicitWidth + 40
        height: wordRow.implicitHeight + 24
        layer.enabled: true
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Theme.accent
            shadowBlur: 1.0
            shadowOpacity: 0.85
            shadowHorizontalOffset: 0
            shadowVerticalOffset: 0
            blurMax: 48
        }
        Row {
            id: wordRow
            anchors.centerIn: parent
            spacing: 0
            Text {
                text: "ULTIMIT"
                font.family: "Michroma"; font.pixelSize: root.wordSize
                font.letterSpacing: root.wordSize * 0.14
                // lit glass letters: white core fading to the accent at the foot
                color: "white"
                layer.enabled: true
                layer.effect: MultiEffect {
                    colorizationColor: Theme.accent
                    colorization: 0.18
                    brightness: 0.05
                }
            }
        }
    }

    Text {   // caption over the word, right-aligned with it
        id: caption
        anchors.right: word.right; anchors.rightMargin: 26
        anchors.bottom: word.top; anchors.bottomMargin: -10
        z: 2
        text: "VISTA  ·  OPERATING SYSTEM"
        color: Qt.rgba(Theme.fg.r, Theme.fg.g, Theme.fg.b, 0.7)
        font.family: Theme.mono; font.pixelSize: Theme.type.label
        font.letterSpacing: 5
    }

    ShaderEffectSource {   // mirrored copy on the glass floor
        id: reflection
        sourceItem: word
        width: word.width; height: word.height
        // mirror about the letters' foot (12 px of glow padding under them)
        y: word.height - 24
        transform: Scale { origin.y: reflection.height / 2; yScale: -1 }
        opacity: 0.45
        layer.enabled: true
        layer.effect: MultiEffect { maskEnabled: true; maskSource: floorMask; blurEnabled: true; blur: 0.25; blurMax: 12 }
    }
    Item {
        id: floorMask
        width: word.width; height: word.height
        visible: false
        layer.enabled: true
        Rectangle {
            anchors.fill: parent
            // the mask is applied before the flip: opaque near the word (bottom), gone at the top
            gradient: Gradient {
                GradientStop { position: 0.5; color: "transparent" }
                GradientStop { position: 1.0; color: "black" }
            }
        }
    }
}
