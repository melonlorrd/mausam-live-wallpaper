import Foundation
import Testing
@testable import MausamLiveWallpaper

@Suite struct WallpaperMirrorRulesTests {
    typealias Rules = WallpaperMirrorRules
    let stills = URL(fileURLWithPath: "/Users/u/Library/Caches/mausam-live-wallpaper/wallpaper", isDirectory: true)

    private func wallpaper(_ path: String, scaling: Int? = 3) -> Rules.Wallpaper {
        .init(url: URL(fileURLWithPath: path).absoluteString, scaling: scaling, allowClipping: true)
    }

    @Test func recordRoundTrip() throws {
        let record = Rules.OriginalRecord(wallpapers: ["1": wallpaper("/Users/u/Pictures/hills.png")])
        let decoded = try JSONDecoder().decode(Rules.OriginalRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded == record)
    }

    @Test func recordsUserWallpaper() {
        let record = Rules.updatedRecord(.init(), current: [1: wallpaper("/Users/u/Pictures/hills.png")], stillsFolder: stills)
        #expect(record.wallpapers["1"] == wallpaper("/Users/u/Pictures/hills.png"))
    }

    @Test func ownStillsNeverReplaceTheRecord() {
        let original = Rules.OriginalRecord(wallpapers: ["1": wallpaper("/Users/u/Pictures/hills.png")])
        let updated = Rules.updatedRecord(original, current: [1: wallpaper(stills.path + "/1-a.png")], stillsFolder: stills)
        #expect(updated == original)
        let fromNothing = Rules.updatedRecord(.init(), current: [1: wallpaper(stills.path + "/1-b.png")], stillsFolder: stills)
        #expect(fromNothing.wallpapers.isEmpty)
    }

    @Test func newerUserChoiceReplacesOlder() {
        let original = Rules.OriginalRecord(wallpapers: ["1": wallpaper("/Users/u/Pictures/hills.png")])
        let updated = Rules.updatedRecord(original, current: [1: wallpaper("/Users/u/Pictures/sea.png")], stillsFolder: stills)
        #expect(updated.wallpapers["1"]?.url.hasSuffix("sea.png") == true)
    }

    @Test func unknownDisplayGetsLowestDisplayEntry() {
        let record = Rules.OriginalRecord(wallpapers: ["7": wallpaper("/b.png"), "3": wallpaper("/a.png")])
        #expect(record.wallpaper(for: 3)?.url.hasSuffix("/a.png") == true)
        #expect(record.wallpaper(for: 99)?.url.hasSuffix("/a.png") == true)
    }

    @Test func alternatesStillNames() {
        #expect(Rules.nextStillName(for: 5, current: nil) == "5-a.png")
        #expect(Rules.nextStillName(for: 5, current: URL(fileURLWithPath: "/x/hills.png")) == "5-a.png")
        #expect(Rules.nextStillName(for: 5, current: stills.appendingPathComponent("5-a.png")) == "5-b.png")
        #expect(Rules.nextStillName(for: 5, current: stills.appendingPathComponent("5-b.png")) == "5-a.png")
    }

    @Test func spaceRefresh() {
        let latest = stills.appendingPathComponent("5-a.png")
        // Nothing mirrored yet.
        #expect(Rules.spaceRefresh(for: 5, current: URL(fileURLWithPath: "/x/hills.png"), latest: nil) == .none)
        // The user's own wallpaper, an older still, or no wallpaper on this Space: set the latest still.
        #expect(Rules.spaceRefresh(for: 5, current: URL(fileURLWithPath: "/x/hills.png"), latest: latest) == .set(name: "5-a.png"))
        #expect(Rules.spaceRefresh(for: 5, current: stills.appendingPathComponent("5-b.png"), latest: latest)
                == .set(name: "5-a.png"))
        #expect(Rules.spaceRefresh(for: 5, current: nil, latest: latest) == .set(name: "5-a.png"))
        // Same path as the latest still: possibly a stale cached copy, so a clone under the other name.
        #expect(Rules.spaceRefresh(for: 5, current: latest, latest: latest) == .clone(from: "5-a.png", to: "5-b.png"))
    }

    @Test func signatureDetectsChange() {
        let width = 64, height = 48
        var frame = [UInt8](repeating: 20, count: width * height * 4)
        let a = frame.withUnsafeBytes { Rules.signature(bgra: $0, width: width, height: height, bytesPerRow: width * 4) }
        #expect(Rules.difference(a, a) == 0)
        for index in stride(from: 0, to: frame.count, by: 4) { frame[index + 2] = 60 }  // red channel up
        let b = frame.withUnsafeBytes { Rules.signature(bgra: $0, width: width, height: height, bytesPerRow: width * 4) }
        #expect(Rules.difference(a, b) > Rules.minimumDifference)
        #expect(Rules.difference(a, []) == 1)
    }
}
