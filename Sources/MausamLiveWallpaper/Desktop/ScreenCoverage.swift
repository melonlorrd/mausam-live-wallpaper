import CoreGraphics
import Foundation

/// Fallback occlusion test from the window list (docs/desktop-integration.md, Visibility).
/// A full-screen app's Space still reports our window as visible, so `occlusionState` alone misses it.
enum ScreenCoverage {
    /// The parts of a `CGWindowListCopyWindowInfo` entry this test needs. Bounds are in global
    /// display coordinates (origin top-left of the primary display), like `CGDisplayBounds`.
    struct WindowInfo: Equatable, Sendable {
        var layer: Int
        var alpha: Double
        var bounds: CGRect
    }

    /// A display is covered when a visible normal-layer window spans it, except for a strip at the top
    /// of height `topAllowance`: full-screen apps on displays with a notch start below it.
    static func isCovered(display: CGRect, topAllowance: CGFloat, windows: [WindowInfo]) -> Bool {
        var required = display
        required.origin.y += topAllowance
        required.size.height -= topAllowance
        return windows.contains { window in
            window.layer == 0 && window.alpha > 0 && window.bounds.contains(required)
        }
    }

    /// Reads the on-screen windows of other processes. Bounds, layer and alpha need no permission.
    static func onScreenWindows(excludingProcess pid: pid_t) -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard (entry[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) != pid,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary) else { return nil }
            return WindowInfo(layer: layer, alpha: entry[kCGWindowAlpha as String] as? Double ?? 1, bounds: bounds)
        }
    }
}
