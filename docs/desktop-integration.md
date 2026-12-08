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

The real system wallpaper shows briefly whenever our window is absent (login, Mission Control thumbnails, transitions). README tells users to set it to a dark solid colour (for example `#05080F`). The app does not change it.
