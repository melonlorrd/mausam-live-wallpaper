import Foundation
import Testing
@testable import MausamLiveWallpaper

/// docs/roadmap.md task 4.3: store/load round trip; eviction.
@Suite struct WeatherCacheTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("weather-cache-\(UUID().uuidString)", isDirectory: true)
    }

    private func field(latitude: Double) -> FieldForecast {
        let region = RegionMath.makeRegion(around: Coordinate(latitude: latitude, longitude: 10), width: 8, aspect: 2, spacing: 1)
        let grid = RegionMath.makeGrid(for: region)
        let n = grid.points.count * 2
        return FieldForecast(grid: grid, times: [Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 3600)],
                             windU: (0..<n).map(Float.init), windV: [Float](repeating: -1, count: n),
                             cloudLow: [Float](repeating: 0.25, count: n), cloudMid: [Float](repeating: 0.5, count: n),
                             cloudHigh: [Float](repeating: 0.75, count: n), precipitation: [Float](repeating: 0.1, count: n),
                             fetchedAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private func fieldFiles(_ directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasPrefix("field-") }.sorted()
    }

    private func setModified(_ directory: URL, _ region: Region, _ seconds: TimeInterval) throws {
        let url = directory.appendingPathComponent("field-\(WeatherCache.key(for: region)).json")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    @Test func keyFormat() {
        let region = Region(center: Coordinate(latitude: 13, longitude: 78), width: 24, height: 15, spacing: 1)
        #expect(WeatherCache.key(for: region) == "13.00_78.00_24.00_15.00_1.00")
    }

    @Test func roundTripThroughDisk() async {
        let directory = temporaryDirectory()
        let original = field(latitude: 20)
        await WeatherCache(directory: directory).store(original)
        // A new cache (next launch) has nothing in memory and reads the file.
        #expect(await WeatherCache(directory: directory).field(for: original.grid.region) == original)
        #expect(await WeatherCache(directory: directory).field(for: field(latitude: 30).grid.region) == nil)
    }

    @Test func keepsTheFiveMostRecentlyUsed() async throws {
        let directory = temporaryDirectory()
        let cache = WeatherCache(directory: directory)
        let regions = (0..<6).map { field(latitude: Double($0 * 10)) }
        for (age, forecast) in regions.prefix(5).enumerated() {
            await cache.store(forecast)
            try setModified(directory, forecast.grid.region, 1_000 + Double(age))  // region 0 oldest
        }
        // Reading region 0 marks it as used, so region 1 becomes the oldest.
        #expect(await WeatherCache(directory: directory).field(for: regions[0].grid.region) != nil)
        await cache.store(regions[5])
        #expect(fieldFiles(directory).count == 5)
        #expect(await WeatherCache(directory: directory).field(for: regions[1].grid.region) == nil)
        #expect(await WeatherCache(directory: directory).field(for: regions[0].grid.region) != nil)
    }

    @Test func corruptFileIsDeletedAndTreatedAsMissing() async throws {
        let directory = temporaryDirectory()
        let forecast = field(latitude: 40)
        await WeatherCache(directory: directory).store(forecast)
        let url = directory.appendingPathComponent("field-\(WeatherCache.key(for: forecast.grid.region)).json")
        try Data("{ not json".utf8).write(to: url)
        #expect(await WeatherCache(directory: directory).field(for: forecast.grid.region) == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func pointRoundTrip() async {
        let directory = temporaryDirectory()
        let point = PointForecast(coordinate: Coordinate(latitude: 13, longitude: 78), time: Date(timeIntervalSince1970: 1_800_000_000),
                                  temperature: 21.5, relativeHumidity: 80, surfacePressure: 917.8, windSpeed: 2.9, windDirection: 57,
                                  cloudCover: 0.89, precipitation: 0, isDay: false, fetchedAt: Date(timeIntervalSince1970: 1_800_000_060))
        await WeatherCache(directory: directory).store(point)
        #expect(await WeatherCache(directory: directory).latestPoint() == point)
    }
}
