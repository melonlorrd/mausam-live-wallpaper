import Foundation
import os

/// Forecasts in memory and on disk (docs/weather-data.md, Cache; data-model.md, Persistence formats).
actor WeatherCache {
    static let maximumFieldFiles = 5

    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "cache")
    private let directory: URL
    private var fields: [String: FieldForecast] = [:]
    private var point: PointForecast?

    init(directory: URL = AppPaths.cacheDirectory) {
        self.directory = directory
    }

    /// `key = "\(lat0)_\(lon0)_\(W)_\(H)_\(spacing)"` with values formatted `%.2f`.
    nonisolated static func key(for region: Region) -> String {
        [region.center.latitude, region.center.longitude, region.width, region.height, region.spacing]
            .map { String(format: "%.2f", $0) }.joined(separator: "_")
    }

    private func fieldURL(_ key: String) -> URL { directory.appendingPathComponent("field-\(key).json") }
    private var pointURL: URL { directory.appendingPathComponent("point.json") }

    // MARK: Fields

    /// From memory, else from disk (whatever its age). Reading marks the file as recently used.
    func field(for region: Region) -> FieldForecast? {
        let key = Self.key(for: region)
        if let cached = fields[key] {
            touch(fieldURL(key))
            return cached
        }
        guard let loaded: FieldForecast = read(fieldURL(key)) else { return nil }
        fields[key] = loaded
        touch(fieldURL(key))
        return loaded
    }

    func store(_ field: FieldForecast) {
        let key = Self.key(for: field.grid.region)
        fields[key] = field
        write(field, to: fieldURL(key))
        evictFieldFiles()
    }

    /// Keeps the `maximumFieldFiles` most recently modified field files.
    private func evictFieldFiles() {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("field-") && $0.pathExtension == "json" }
        guard files.count > Self.maximumFieldFiles else { return }
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
        }
        for url in files.sorted(by: { modified($0) > modified($1) }).dropFirst(Self.maximumFieldFiles) {
            try? FileManager.default.removeItem(at: url)
            let key = String(url.deletingPathExtension().lastPathComponent.dropFirst("field-".count))
            fields[key] = nil
            logger.info("Evicted cached field \(key, privacy: .public)")
        }
    }

    // MARK: Point

    func latestPoint() -> PointForecast? {
        if point == nil { point = read(pointURL) }
        return point
    }

    func store(_ newPoint: PointForecast) {
        point = newPoint
        write(newPoint, to: pointURL)
    }

    // MARK: Disk

    private func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            // Corrupt or from an older format: delete and treat as missing.
            try? FileManager.default.removeItem(at: url)
            logger.error("Deleted unreadable cache file \(url.lastPathComponent, privacy: .public)")
            return nil
        }
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            logger.error("Could not write \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }
}
