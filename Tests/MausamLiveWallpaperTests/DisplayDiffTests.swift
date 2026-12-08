import CoreGraphics
import Testing
@testable import MausamLiveWallpaper

@Suite struct DisplayDiffTests {
    @Test func unchangedDisplays() {
        let diff = DisplayDiff.compare(existing: [1, 2], current: [1, 2])
        #expect(diff == .init(added: [], removed: [], kept: [1, 2]))
    }

    @Test func displayAdded() {
        let diff = DisplayDiff.compare(existing: [1], current: [1, 5])
        #expect(diff == .init(added: [5], removed: [], kept: [1]))
    }

    @Test func displayRemoved() {
        let diff = DisplayDiff.compare(existing: [1, 5], current: [1])
        #expect(diff == .init(added: [], removed: [5], kept: [1]))
    }

    @Test func displayReplacedAndOrderPreserved() {
        let diff = DisplayDiff.compare(existing: [3, 4], current: [9, 4, 8])
        #expect(diff == .init(added: [9, 8], removed: [3], kept: [4]))
    }

    @Test func startFromNothing() {
        let diff = DisplayDiff.compare(existing: [], current: [2, 1])
        #expect(diff == .init(added: [2, 1], removed: [], kept: []))
    }
}
