// Wallpaper.qml - the desktop background (layer: background, no exclusive zone): a picture
// (Config.wallpaper, fitted per Config.wallpaperFit) or the generative shards.
// Port of genShards / genHex / drawWall from docs/design/mockup.html, including the
// seeded PRNG, so the picture matches the mockup. Also hosts the Wordmark and the photo frames.
//
// Cost control: WallpaperArt draws the moving parts on the GPU and the still parts once.
// Nothing runs when motion is off, while any window is open on this screen (moving glass behind text
// costs GPU time and distracts), or while a fullscreen window is up. That includes the pointer / audio /
// window-change reactions of the shards, see WallpaperArt.qml. It carries on where it stopped.
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: win

    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: Theme.bg1
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "ultimit-wallpaper"

    // A picture when one is set and it loads; otherwise (or if the file is gone) the shards.
    // A fullscreen window on any screen stops the animation until it goes (Config.desktopPaused).
    readonly property bool covered: Config.isCovered(win.screen ? win.screen.name : "")
    readonly property bool still: win.covered || win.windowsHere || Config.desktopPaused
    readonly property bool picture: Config.wallpaper !== "" && pic.status !== Image.Error
    WallpaperArt { id: cv; anchors.fill: parent; visible: !win.picture && !Theme.vista; active: win.visible && !win.picture && !Theme.vista && !win.still
                   animate: Config.fxWallpaper
                   reactPointer: Config.reactPointer && !Config.fxLight; reactAudio: Config.fxReactAudio }
    // Ultimit Vista: the aurora takes the shards' place (a picture wallpaper still wins).
    Loader {
        id: auroraLd
        anchors.fill: parent
        active: Theme.vista && !win.picture
        sourceComponent: VistaAurora {
            active: win.visible && !win.still
            animate: Config.fxWallpaper
            reactPointer: Config.reactPointer
        }
    }
    // Snow over the shards or the picture (Frostbite / Blizzard; hidden on every other skin).
    // It falls on the shards' clock while they move, so both land in the same repaint.
    SnowLayer {
        id: snow
        anchors.fill: parent
        running: win.visible && !win.still && Config.fxWallpaper
        synced: cv.running
    }
    Connections {
        target: cv
        enabled: snow.running
        function onTicked(dt) { snow.clock += dt; }
    }
    // Reactive shards (settings: Appearance > Effects). The position is only stored; the art reads it
    // on its own step. A picture wallpaper has nothing to react.
    HoverHandler {
        enabled: cv.running && Config.reactPointer
        onPointChanged: { cv.rawX = point.position.x; cv.rawY = point.position.y; }
        onHoveredChanged: if (!hovered) { cv.rawX = -1; cv.rawY = -1; }
    }
    HoverHandler {   // the aurora's pointer lamp
        enabled: auroraLd.item !== null && Config.reactPointer
        onPointChanged: { auroraLd.item.rawX = point.position.x; auroraLd.item.rawY = point.position.y; }
        onHoveredChanged: if (!hovered && auroraLd.item) { auroraLd.item.rawX = -1; auroraLd.item.rawY = -1; }
    }
    Connections {   // Ultimit has no workspaces: the active window changing stands in for a switch
        target: ToplevelManager
        enabled: Config.reactWorkspace && !Config.fxLight
        function onActiveToplevelChanged() { cv.kick(); }
    }
    Image {
        id: pic
        anchors.fill: parent
        visible: win.picture && status === Image.Ready
        source: Config.wallpaper !== "" ? "file://" + Config.wallpaper : ""
        fillMode: ({ fill: Image.PreserveAspectCrop, fit: Image.PreserveAspectFit, stretch: Image.Stretch,
                     center: Image.Pad })[Config.wallpaperFit] ?? Image.PreserveAspectCrop
        sourceSize: Config.wallpaperFit === "center" ? Qt.size(0, 0) : Qt.size(win.width, win.height)   // 0x0: natural size
        asynchronous: true
        smooth: true
        cache: false
    }

    MouseArea {   // right-click on the empty desktop opens the context menu
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        onClicked: mouse => Config.openMenu(win.screen ? win.screen.name : "", mouse.x, mouse.y)
    }

    // The shell has no cheap window geometry (the foreign-toplevel protocol carries none), so the
    // wordmark fades whenever a non-minimized window is on this output.
    readonly property bool windowsHere: {
        const name = win.screen ? win.screen.name : "";
        for (const t of ToplevelManager.toplevels.values) {
            if (t.minimized) continue;
            for (const s of t.screens) if (s && s.name === name) return true;
        }
        return false;
    }
    VistaWordmark {
        visible: Theme.vista
        dimmed: win.windowsHere
        anchors.right: parent.right
        anchors.rightMargin: 16
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Config.insetBottom + 14
    }
    Loader {   // Ultimit Vista desktop gadgets, right side under the top bar (only loaded on Vista: the meter wakes SysStats)
        active: Theme.vista
        anchors.right: parent.right
        anchors.rightMargin: 28
        y: (Config.isMainScreen(win.screen ? win.screen.name : "") ? Config.insetTop : 0) + 28
        sourceComponent: VistaGadgets {
            dimmed: win.windowsHere
            live: !win.covered && !Config.desktopPaused
        }
    }
    Wordmark {
        visible: !Theme.vista
        dimmed: win.windowsHere
        anchors.right: parent.right
        anchors.rightMargin: 30
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Config.insetBottom + 50
    }

    Loader {   // the optional desktop clock (Settings > Appearance), clear of the rail and bars
        id: deskClock
        readonly property string pos: Config.desktopClockPos
        readonly property string scr: win.screen ? win.screen.name : ""
        readonly property real insetL: Config.showsBars(scr) ? Config.insetLeft : 0
        readonly property real insetT: Config.isMainScreen(scr) ? Config.insetTop : 0
        active: Config.desktopClock
        x: Math.round(pos === "center" ? insetL + (win.width - insetL - width) / 2 : insetL + 28)
        y: Math.round(pos === "center" ? (win.height - height) / 2
                      : pos === "bottomleft" ? win.height - Config.insetBottom - 28 - height : insetT + 28)
        sourceComponent: DesktopClock {
            live: !win.covered
            screenWidth: win.width
        }
    }

    Item {   // photo frames on this screen (Frames.qml), over the picture, under every window
        anchors.fill: parent
        Repeater {
            model: Frames.ids
            PhotoFrame {
                required property string modelData
                frameId: modelData
                screenName: win.screen ? win.screen.name : ""
                visible: f !== null && f.screen === screenName
            }
        }
    }
}
