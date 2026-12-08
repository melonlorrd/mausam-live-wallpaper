# Desktop Integration

The app draws into one borderless window per display, placed behind the desktop icons. This is Milestone 1 and gates everything else (see [roadmap.md](roadmap.md)).

## Window configuration

```swift
let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
window.ignoresMouseEvents = true
window.isOpaque = true
window.backgroundColor = .black
window.hasShadow = false
window.isReleasedWhenClosed = false
window.setFrame(screen.frame, display: true)
window.contentView = metalView          // MTKView
window.orderFront(nil)                  // never makeKey / activate
```

`MTKView` settings: `colorPixelFormat = .bgra8Unorm`, `framebufferOnly = true`, `enableSetNeedsDisplay = false`, `preferredFramesPerSecond` from `RenderState`, `isPaused` per the per-frame order in [rendering.md](rendering.md#per-frame-order). `autoResizeDrawable = true`.

If testing shows icons drawn **under** our window, try `CGWindowLevelForKey(.desktopWindow) + 1` and `CGWindowLevelForKey(.desktopIconWindow) - 1` and record the result in [overview.md](overview.md).

## Test checklist

- [ ] Desktop icons visible and clickable; icons hidden (`defaults write com.apple.finder CreateDesktop false; killall Finder`, revert with `true`).
- [ ] Finder: selecting icons, rubber-band selection, right-click menu, drag-and-drop to the desktop.
- [ ] Sonoma+ "Click wallpaper to reveal desktop" (System Settings → Desktop & Dock), both "Always" and "Only in Stage Manager".
- [ ] Spaces: switching, adding and removing; the window appears on every Space.
- [ ] Mission Control and App Exposé.
- [ ] Stage Manager on and off.
- [ ] Full-screen apps (wallpaper not visible there; rendering should stop).
- [ ] Show Desktop (F11 or trackpad spread).
- [ ] Adding and removing displays, changing resolution and scale, clamshell mode.
- [ ] Sleep/wake, display sleep (`pmset displaysleepnow`), screen lock (Ctrl-Cmd-Q), fast user switching.
- [ ] Quit leaves no stray windows and the LaunchAgent does not restart it; `scripts/restart.sh` starts it again.
- [ ] Killing the process (`kill -9`) makes the LaunchAgent restart it within about 10 s.
- [ ] Logging out and in starts it automatically.
- [ ] Cmd-Tab, the Dock and Mission Control never show the app or its window.

## Displays

- Observe `NSApplication.didChangeScreenParametersNotification`; diff screens by `CGDirectDisplayID` (`screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]`), add/remove windows and update frames.
- Each display has its own window, `MTKView` and per-display textures. Simulation and weather textures are shared.
- The primary display is `NSScreen.screens[0]`; its aspect defines the region (D12 in [overview.md](overview.md)).

## Visibility

| State | Detect with | `RenderState` |
|---|---|---|
| Fully covered / full-screen app on this Space | `NSWindow.didChangeOcclusionStateNotification`, check `occlusionState.contains(.visible)` | `.paused(.occluded)` when **all** windows are occluded |
| Display asleep | `NSWorkspace.screensDidSleepNotification` / `screensDidWakeNotification` | `.paused(.displayAsleep)` |
| System sleep | `NSWorkspace.willSleepNotification` / `didWakeNotification` | `.paused(.systemSleep)` |
| Screen locked | `DistributedNotificationCenter` `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked` | `.paused(.screenLocked)` |
| User pause | Menu | `.paused(.userPaused)` |

With multiple displays, pause only the views whose windows are occluded; the simulation keeps running while at least one display is visible.

"Partially covered" is not tracked.

**Early check:** confirm in Milestone 1 that `occlusionState` changes for desktop-level windows when a normal window covers the screen. If it does not, record that in [overview.md](overview.md) and use this fallback, evaluated on `NSWorkspace.activeSpaceDidChangeNotification` and every 2 s (never per frame): `CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)`, and treat the display as covered if any window at layer 0 has bounds containing the whole display frame.

## System wallpaper

The system wallpaper shows whenever our window is absent: Mission Control thumbnails of other Spaces (always, since thumbnails exclude `.canJoinAllSpaces` windows), login before launch, crash restarts. Space switching and the current Space in Mission Control show our window (verified). So the app mirrors itself into the system wallpaper (D31):

- **Capture:** `WallpaperMirror` (`@MainActor`) renders one frame per display into an offscreen texture at display pixel size, outside the render loop, then reads it back and encodes PNG off the main actor (`CGImageDestination`). No Screen Recording permission needed.
- **When:** every 5 min while rendering, plus on pause, quit (before `exit`), region change and display change. Skip if the mean per-channel difference from the last written still is below 1/255.
- **Where:** `~/Library/Caches/mausam-live-wallpaper/wallpaper/<displayID>-a.png` / `-b.png`, alternating, because macOS caches wallpaper by path.
- **Set:** `NSWorkspace.shared.setDesktopImageURL(_:for:options:)` per screen, options `[.imageScaling: NSImageScaling.scaleProportionallyUpOrDown, .allowClipping: true]`. Failure is logged, never fatal.
- **Original:** before the first set, if `original-wallpaper.json` (same cache folder) does not exist, write `{displayID: url}` from `desktopImageURL(for:)`, skipping URLs already inside our cache folder. Never overwritten afterwards.
- **Restore:** `mausam-live-wallpaper restore-wallpaper` sets each recorded URL back (screens matched by display ID; unknown screens get the first entry), deletes the record, exits 0. Called by `uninstall.sh` before files are removed.
- `"mirrorSystemWallpaper": false`: no capture or set; nothing restored automatically.
