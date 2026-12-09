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

`MTKView` settings: `colorPixelFormat = .bgra8Unorm`, `framebufferOnly = true`, `enableSetNeedsDisplay = false`, `autoResizeDrawable = true`. `isPaused` stays true: frames come from the view's own `displayLink(target:selector:)` with `preferredFrameRateRange` fixed at the `RenderState` frame rate, paused with the render state (task 6.2: MTKView's link fires on every refresh, 120 Hz on ProMotion, and skips to reach 30 fps). `preferredFramesPerSecond` still carries the rate to the renderer's step timing.

If testing shows icons drawn **under** our window, try `CGWindowLevelForKey(.desktopWindow) + 1` and `CGWindowLevelForKey(.desktopIconWindow) - 1` and record the result in [overview.md](overview.md).

## Test checklist

- [x] Desktop icons visible and clickable; icons hidden (`defaults write com.apple.finder CreateDesktop false; killall Finder`, revert with `true`).
- [x] Finder: selecting icons, rubber-band selection, right-click menu, drag-and-drop to the desktop.
- [x] Sonoma+ "Click wallpaper to reveal desktop" (System Settings → Desktop & Dock), both "Always" and "Only in Stage Manager". "Always" passes, with Stage Manager off and on; the "Only in Stage Manager" setting behaves like "Always" with Stage Manager on, so it was not switched separately.
- [x] Spaces: switching, adding and removing; the window appears on every Space. A new Space shows the mirrored still and the live window. Other Spaces' Mission Control thumbnails need the wallpaper mirror, D31.)
- [x] Mission Control and App Exposé (both keep rendering behind).
- [x] Stage Manager on and off.
- [x] Full-screen apps (wallpaper not visible there; rendering should stop). Needs the fallback below.
- [x] Show Desktop (F11 or trackpad spread).
- [x] Adding and removing displays, changing resolution and scale, clamshell mode. Resolution and scale change passes (window and still follow). **Known limitation:** adding/removing a display and clamshell untested (no second display available, 2026-12-08); the add/remove logic is covered by `DisplayDiffTests`.
- [x] Sleep/wake, display sleep (`pmset displaysleepnow`), screen lock (Ctrl-Cmd-Q), fast user switching. System sleep, display sleep and lock pause and resume (log: `systemSleep`, `displayAsleep`, `screenLocked`, then running within 2 s of unlock). **Known limitation:** fast user switching untested.
- [x] Quit leaves no stray windows and the LaunchAgent does not restart it; `scripts/restart.sh` starts it again.
- [x] Killing the process (`kill -9`) makes the LaunchAgent restart it within about 10 s. Measured about 1 s.
- [x] Logging out and in starts it automatically.
- [x] Cmd-Tab, the Dock and Mission Control never show the app or its window.

Re-run 2026-12-09 (task 7.3) on the installed LaunchAgent build after the 6.2 display-link change, with render CPU as the indicator: Mission Control keeps rendering (2.9 %), a full-screen app pauses (0.05 %) and leaving it resumes (3.7 %), Show Desktop renders (3.9 %); `kill -9` restarted in under 1 s; Quit stays quit with no windows left; `scripts/restart.sh` starts it; `lsappinfo` reports type UIElement (no Dock, no Cmd-Tab). A fresh config folder gets the commented default and the README flow works (7.2). Not re-run (need the maintainer at the Mac): Finder icon interaction, lock, system and display sleep, logout/login; they were verified in Milestone 1, and pausing now stops the display link through the same `setRendering` path checked above. Still untested: second display, clamshell, fast user switching; the 24 h run (6.3, not run).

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

**Early check result (2026-12-08, macOS 27.2, notched MacBook Pro):** `occlusionState` is unreliable for full-screen apps: sometimes it stays `.visible` on a full-screen Space, because the app's window starts below the notch (y = 33 pt, notch 32 pt) and macOS's own full-screen backdrop window is not counted. A zoomed window never covers the menu bar and Dock strips, so it correctly keeps rendering.

**Fallback (always on, `ScreenCoverage`):** evaluated on `NSWorkspace.activeSpaceDidChangeNotification` and every 2 s (never per frame). `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements])`, own process excluded; a display is covered if any window at layer 0 with alpha > 0 contains `CGDisplayBounds` minus a top strip of `max(safeAreaInsets.top, frame.maxY - visibleFrame.maxY, NSStatusBar.system.thickness)`, all read per screen at runtime (no per-model constants; notch-less displays get `safeAreaInsets.top = 0`). Covered = `ScreenCoverage` or not `.visible`; the D30 grace applies to both. Known effect: with the Dock hidden, a zoomed window counts as covered (only the translucent menu bar strip would show the paused frame). Untested: notch-less displays (iMac, external), auto-hidden menu bar on a notched display (strip may be 0, leaving only the notch inset).

## System wallpaper

The system wallpaper shows whenever our window is absent: Mission Control thumbnails of other Spaces (always, since thumbnails exclude `.canJoinAllSpaces` windows), login before launch, crash restarts. Space switching and the current Space in Mission Control show our window (verified). So the app mirrors itself into the system wallpaper (D31):

- **Capture:** `WallpaperMirror` (`@MainActor`) renders one frame per display into an offscreen texture at display pixel size, outside the render loop, then reads it back and encodes PNG off the main actor (`CGImageDestination`). No Screen Recording permission needed. Views draw in sRGB (`MTKView.colorspace`) and stills are tagged sRGB, so they match the live view (measured: within 1 step of 255).
- **When:** once shaders are ready at launch, every 5 min while rendering, on pause, quit (before `exit`), display change and region change (from Milestone 3). Requests during a run merge into one more run. Skip if the pixel size is unchanged and the mean per-channel difference from the last still, sampled on a 32×32 grid, is below 1/255.
- **Where:** `~/Library/Caches/mausam-live-wallpaper/wallpaper/<displayID>-a.png` / `-b.png`, alternating, because macOS caches wallpaper by path.
- **Set:** `NSWorkspace.shared.setDesktopImageURL(_:for:options:)` per screen, options `[.imageScaling: NSImageScaling.scaleProportionallyUpOrDown, .allowClipping: true]`. Failure is logged, never fatal.
- **Spaces:** macOS keeps a wallpaper per Space and the call changes only the current one (found 2026-12-09: other Spaces kept a night still in the morning; "Show on all Spaces" does not change this; picking an image in System Settings does write every Space). So on `activeSpaceDidChangeNotification`, after 1 s (swipes coalesce), each display of the new Space gets the latest still: set it if the Space shows anything else; if it already points at the latest still's path it may show an older cached copy, so clone the still (APFS, no pixel copy) to the other name and set that (`WallpaperMirrorRules.spaceRefresh`). No render. Skipped while a mirror runs. Limit: in Mission Control a Space not visited since the last still shows the still from its last visit.
- **Original:** before each set, record the display's current wallpaper (URL, `imageScaling`, `allowClipping`) in `original-wallpaper.json` (same cache folder) unless it is one of our stills. A wallpaper the user picks while the app runs therefore replaces the older entry, and uninstall restores their latest choice.
- **Restore:** `mausam-live-wallpaper restore-wallpaper` sets each recorded wallpaper back with its scaling and clipping (screens matched by display ID; unknown screens get the lowest display ID's entry; missing files are left alone), deletes the record and exits 0, or exits 1 if setting one failed (record kept). No record: prints so, exits 0. macOS applies the change a moment after the command exits. Called by `uninstall.sh` before files are removed.
- `"mirrorSystemWallpaper": false`: no capture or set; nothing restored automatically. Until `ConfigStore` (task 3.3) the mirror is always on.
