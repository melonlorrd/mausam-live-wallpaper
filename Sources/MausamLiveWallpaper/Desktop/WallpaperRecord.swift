import CoreGraphics
import Foundation

/// Where the app keeps its caches (docs/app-and-settings.md, Files on disk).
enum AppPaths {
    static var cacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        return caches.appendingPathComponent(AppInfo.executableName, isDirectory: true)
    }
}

/// Pure rules of the wallpaper mirror (docs/desktop-integration.md, System wallpaper).
enum WallpaperMirrorRules {
    static let stillsFolderName = "wallpaper"
    static let originalRecordName = "original-wallpaper.json"

    /// One display's wallpaper as the user set it. Scaling and clipping are kept so a restore looks the same.
    struct Wallpaper: Codable, Equatable, Sendable {
        var url: String
        var scaling: Int?  // NSImageScaling raw value
        var allowClipping: Bool?
    }

    /// The user's own wallpapers by display ID, so `restore-wallpaper` can put them back.
    struct OriginalRecord: Codable, Equatable, Sendable {
        var wallpapers: [String: Wallpaper] = [:]

        /// Wallpaper for a display; unknown displays get the entry of the lowest display ID.
        func wallpaper(for displayID: CGDirectDisplayID) -> Wallpaper? {
            wallpapers[String(displayID)]
                ?? wallpapers.keys.compactMap(UInt32.init).sorted().first.flatMap { wallpapers[String($0)] }
        }
    }

    /// Records each display's current wallpaper unless it is one of our stills, replacing older entries:
    /// a wallpaper the user chose while the app ran is the one they want back.
    static func updatedRecord(
        _ record: OriginalRecord, current: [CGDirectDisplayID: Wallpaper], stillsFolder: URL
    ) -> OriginalRecord {
        var updated = record
        for (displayID, wallpaper) in current {
            guard let url = URL(string: wallpaper.url), !isOwnStill(url, stillsFolder: stillsFolder) else { continue }
            updated.wallpapers[String(displayID)] = wallpaper
        }
        return updated
    }

    static func isOwnStill(_ url: URL, stillsFolder: URL) -> Bool {
        url.standardizedFileURL.deletingLastPathComponent().path == stillsFolder.standardizedFileURL.path
    }

    /// Alternates between two names, because macOS caches a wallpaper by path and ignores a rewrite.
    static func nextStillName(for displayID: CGDirectDisplayID, current: URL?) -> String {
        current?.lastPathComponent == "\(displayID)-a.png" ? "\(displayID)-b.png" : "\(displayID)-a.png"
    }

    /// What a Space switch does for one display. macOS keeps a wallpaper per Space and
    /// `setDesktopImageURL` changes only the current one, so each Space is brought up to date when visited.
    enum SpaceRefresh: Equatable, Sendable {
        case none
        /// The Space shows another wallpaper: set the latest still.
        case set(name: String)
        /// The Space already points at the latest still's path, but may show an older cached copy of it:
        /// clone the still to the other name and set that.
        case clone(from: String, to: String)
    }

    static func spaceRefresh(for displayID: CGDirectDisplayID, current: URL?, latest: URL?) -> SpaceRefresh {
        guard let latest else { return .none }
        guard let current, current.standardizedFileURL == latest.standardizedFileURL else {
            return .set(name: latest.lastPathComponent)
        }
        return .clone(from: latest.lastPathComponent, to: nextStillName(for: displayID, current: current))
    }

    /// A coarse fingerprint of a BGRA frame: the pixels on an evenly spaced grid.
    static func signature(bgra: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int, grid: Int = 32) -> [UInt8] {
        guard width > 0, height > 0 else { return [] }
        var samples: [UInt8] = []
        samples.reserveCapacity(grid * grid * 3)
        for row in 0..<grid {
            let y = (row * 2 + 1) * height / (grid * 2)
            for column in 0..<grid {
                let offset = y * bytesPerRow + (column * 2 + 1) * width / (grid * 2) * 4
                samples.append(bgra[offset])
                samples.append(bgra[offset + 1])
                samples.append(bgra[offset + 2])
            }
        }
        return samples
    }

    /// Mean absolute per-channel difference in [0, 1]; 1 when the signatures are not comparable.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        let total = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(a.count) / 255
    }

    /// Below one 8-bit step on average a new still would look the same.
    static let minimumDifference = 1.0 / 255
}
