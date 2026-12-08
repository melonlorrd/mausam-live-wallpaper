import CoreGraphics
import Testing
@testable import MausamLiveWallpaper

@Suite struct ScreenCoverageTests {
    let display = CGRect(x: 0, y: 0, width: 1512, height: 982)

    private func window(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, layer: Int = 0, alpha: Double = 1)
        -> ScreenCoverage.WindowInfo {
        .init(layer: layer, alpha: alpha, bounds: CGRect(x: x, y: y, width: w, height: h))
    }

    @Test func fullScreenAppBelowNotchCovers() {
        // Measured: full-screen Calendar on a 14" MacBook Pro starts 33 pt down; the notch is 32 pt.
        #expect(ScreenCoverage.isCovered(display: display, topAllowance: 33, windows: [window(0, 33, 1512, 949)]))
        #expect(!ScreenCoverage.isCovered(display: display, topAllowance: 32, windows: [window(0, 33, 1512, 949)]))
    }

    @Test func zoomedWindowLeavingDockVisibleDoesNotCover() {
        #expect(!ScreenCoverage.isCovered(display: display, topAllowance: 33, windows: [window(0, 33, 1512, 859)]))
    }

    @Test func otherLayersAndInvisibleWindowsIgnored() {
        // The Dock (layer 20) and the menu bar span the screen but do not hide the wallpaper.
        #expect(!ScreenCoverage.isCovered(display: display, topAllowance: 33, windows: [window(0, 0, 1512, 982, layer: 20)]))
        #expect(!ScreenCoverage.isCovered(display: display, topAllowance: 33, windows: [window(0, 0, 1512, 982, alpha: 0)]))
    }

    @Test func windowOnOtherDisplayDoesNotCover() {
        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        #expect(!ScreenCoverage.isCovered(display: second, topAllowance: 0, windows: [window(0, 0, 1512, 982)]))
        #expect(ScreenCoverage.isCovered(display: second, topAllowance: 0, windows: [window(1512, 0, 1920, 1080)]))
    }
}
