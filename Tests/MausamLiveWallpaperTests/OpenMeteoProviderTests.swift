import Foundation
import Testing
@testable import MausamLiveWallpaper

/// docs/roadmap.md task 4.2: decoding with recorded fixtures (single object, array, nulls, error body).
@Suite struct OpenMeteoProviderTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func raw(_ name: String) throws -> [[String: Any]] {
        let object = try JSONSerialization.jsonObject(with: fixture(name))
        if let array = object as? [[String: Any]] { return array }
        return [try #require(object as? [String: Any])]
    }

    private func hourly(_ name: String, point: Int, _ key: String) throws -> [Double?] {
        let values = try #require((try raw(name)[point]["hourly"] as? [String: Any])?[key] as? [Any])
        return values.map { $0 as? Double }
    }

    /// The 2 x 2 block the grid fixtures were recorded for, row 0 north, column 0 west.
    private let grid = RegionGrid(
        region: Region(center: Coordinate(latitude: 12.5, longitude: 77.5), width: 1, height: 1, spacing: 1),
        columns: 2, rows: 2,
        points: [Coordinate(latitude: 13, longitude: 77), Coordinate(latitude: 13, longitude: 78),
                 Coordinate(latitude: 12, longitude: 77), Coordinate(latitude: 12, longitude: 78)])

    @Test func singleLocationIsAnObject() throws {
        let locations = try OpenMeteoProvider.decodeHourly(fixture("forecast-single"))
        #expect(locations.count == 1)
        #expect(locations[0].hourly.time.count == 49)  // past_hours=1 + forecast_hours=48
    }

    @Test func severalLocationsAreAnArrayInRequestOrder() throws {
        let locations = try OpenMeteoProvider.decodeHourly(fixture("forecast-grid"))
        #expect(locations.count == 4)
        let speeds = try (0..<4).map { try hourly("forecast-grid", point: $0, "wind_speed_10m")[0] }
        #expect(locations.map { $0.hourly.wind_speed_10m[0] } == speeds)
    }

    @Test func fieldIsBuiltByPositionWithConversions() throws {
        let field = try OpenMeteoProvider.makeField(grid: grid, locations: OpenMeteoProvider.decodeHourly(fixture("forecast-grid")),
                                                    fetchedAt: Date(timeIntervalSince1970: 0))
        #expect(field.times.count == 49)
        #expect(field.windU.count == 49 * 4)
        // Point 1 (row 0, column 1) at hour 3: u/v from speed and "from" direction, cloud ÷ 100.
        let speed = try #require(try hourly("forecast-grid", point: 1, "wind_speed_10m")[3])
        let direction = try #require(try hourly("forecast-grid", point: 1, "wind_direction_10m")[3])
        let expected = WindMath.components(speed: speed, fromDirection: direction)
        let index = 3 * 4 + 1  // [time][row][column]
        #expect(abs(Double(field.windU[index]) - expected.u) < 1e-4)
        #expect(abs(Double(field.windV[index]) - expected.v) < 1e-4)
        let low = try #require(try hourly("forecast-grid", point: 1, "cloud_cover_low")[3])
        #expect(abs(Double(field.cloudLow[index]) - low / 100) < 1e-6)
    }

    @Test func nullsAreFilledFromNeighbours() throws {
        let field = try OpenMeteoProvider.makeField(grid: grid, locations: OpenMeteoProvider.decodeHourly(fixture("forecast-grid-nulls")),
                                                    fetchedAt: Date())
        let clean = try OpenMeteoProvider.makeField(grid: grid, locations: OpenMeteoProvider.decodeHourly(fixture("forecast-grid")),
                                                    fetchedAt: Date())
        // Hour 0, point 0 had no wind speed: u/v are the mean of its neighbours east (1) and south (2).
        #expect(abs(field.windU[0] - (clean.windU[1] + clean.windU[2]) / 2) < 1e-5)
        #expect(abs(field.windV[0] - (clean.windV[1] + clean.windV[2]) / 2) < 1e-5)
        // Hour 1, point 3 had no low cloud: mean of its neighbours north (1) and west (2).
        #expect(abs(field.cloudLow[4 + 3] - (clean.cloudLow[4 + 1] + clean.cloudLow[4 + 2]) / 2) < 1e-6)
        // Hour 5: every point null, so no neighbours: 0.
        #expect(field.precipitation[(5 * 4)..<(5 * 4 + 4)].allSatisfy { $0 == 0 })
        // Everything else is untouched.
        #expect(field.windU[4...] == clean.windU[4...])
    }

    @Test func fillNullsUsesOriginalValuesOnly() {
        // A row of three with the middle and right missing: the middle averages only the left value,
        // the right has no non-null neighbour and becomes 0 (not the freshly filled middle).
        let out = OpenMeteoProvider.fillNulls([4, nil, nil], columns: 3, rows: 1, hours: 1)
        #expect(out == [4, 4, 0])
    }

    @Test func errorBodyIsReported() throws {
        #expect(OpenMeteoProvider.errorReason(try fixture("forecast-error"))?.hasPrefix("Invalid value") == true)
        #expect(throws: WeatherError.self) { try OpenMeteoProvider.decodeHourly(try fixture("forecast-error")) }
    }

    @Test func disagreeingHoursAreRejected() throws {
        var locations = try OpenMeteoProvider.decodeHourly(fixture("forecast-grid"))
        locations[2].hourly.time[0] += 3600
        #expect(throws: WeatherError.self) {
            try OpenMeteoProvider.makeField(grid: grid, locations: locations, fetchedAt: Date())
        }
    }

    @Test func requestsAreBatchedAndFormatted() throws {
        let points = (0..<250).map { Coordinate(latitude: Double($0) / 10, longitude: 180 + Double($0) / 100) }
        let batches = OpenMeteoProvider.batches(points)
        #expect(batches.map(\.count) == [100, 100, 50])
        #expect(batches.joined().map { $0 } == points)  // order preserved
        let url = try #require(OpenMeteoProvider.fieldURL(for: Array(points.prefix(2))))
        #expect(url.absoluteString.contains("latitude=0.0000,0.1000"))
        #expect(url.absoluteString.contains("longitude=-180.0000,-179.9900"))  // normalised to [-180, 180)
        for parameter in ["wind_speed_unit=ms", "timeformat=unixtime", "past_hours=1", "forecast_hours=48"] {
            #expect(url.absoluteString.contains(parameter))
        }
    }

    @Test func pointForecastDecodes() throws {
        let point = try OpenMeteoProvider.decodePoint(fixture("forecast-point"), coordinate: Coordinate(latitude: 13, longitude: 78),
                                                      fetchedAt: Date(timeIntervalSince1970: 0))
        #expect(point.temperature == 16.8)
        #expect(point.windSpeed == 2.93 && point.windDirection == 57)
        #expect(point.cloudCover == 0.89)
        #expect(point.isDay == false)
    }
}
