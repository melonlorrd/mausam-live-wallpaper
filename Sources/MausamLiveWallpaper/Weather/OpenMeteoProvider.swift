import Foundation
import os

/// Open-Meteo forecast API (docs/weather-data.md). Only grid points, already snapped with the region,
/// are sent (rule 7). Results are matched to grid points by position, never by returned coordinates.
struct OpenMeteoProvider: WeatherProvider {
    static let endpoint = "https://api.open-meteo.com/v1/forecast"
    static let batchSize = 100
    static let pauseBetweenBatches: Duration = .milliseconds(250)
    static let hourlyVariables = [
        "wind_speed_10m", "wind_direction_10m", "cloud_cover_low", "cloud_cover_mid", "cloud_cover_high", "precipitation",
    ].joined(separator: ",")
    static let currentVariables = [
        "temperature_2m", "relative_humidity_2m", "surface_pressure", "wind_speed_10m", "wind_direction_10m",
        "cloud_cover", "precipitation", "is_day",
    ].joined(separator: ",")

    private let session: URLSession

    init(session: URLSession = OpenMeteoProvider.makeSession()) {
        self.session = session
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.httpAdditionalHeaders = ["User-Agent": "\(AppInfo.executableName)/\(AppInfo.version)"]
        return URLSession(configuration: configuration)
    }

    // MARK: Requests

    static func fieldURL(for points: [Coordinate]) -> URL? {
        let latitudes = points.map { String(format: "%.4f", $0.latitude) }.joined(separator: ",")
        let longitudes = points.map { String(format: "%.4f", RegionMath.wrap180($0.longitude)) }.joined(separator: ",")
        return URL(string: "\(endpoint)?latitude=\(latitudes)&longitude=\(longitudes)&hourly=\(hourlyVariables)"
                   + "&wind_speed_unit=ms&timeformat=unixtime&past_hours=1&forecast_hours=48")
    }

    static func pointURL(for c: Coordinate) -> URL? {
        URL(string: String(format: "%@?latitude=%.4f&longitude=%.4f", endpoint, c.latitude, RegionMath.wrap180(c.longitude))
            + "&current=\(currentVariables)&wind_speed_unit=ms&timeformat=unixtime")
    }

    func fetchField(grid: RegionGrid) async throws -> FieldForecast {
        var locations: [HourlyLocation] = []
        for (index, batch) in Self.batches(grid.points).enumerated() {
            if index > 0 { try await Task.sleep(for: Self.pauseBetweenBatches) }
            guard let url = Self.fieldURL(for: batch) else { throw WeatherError.badResponse("bad URL") }
            let decoded = try Self.decodeHourly(try await get(url))
            guard decoded.count == batch.count else {
                throw WeatherError.badResponse("\(decoded.count) results for \(batch.count) points")
            }
            locations += decoded
        }
        return try Self.makeField(grid: grid, locations: locations, fetchedAt: Date())
    }

    func fetchPoint(_ coordinate: Coordinate) async throws -> PointForecast {
        guard let url = Self.pointURL(for: coordinate) else { throw WeatherError.badResponse("bad URL") }
        return try Self.decodePoint(try await get(url), coordinate: coordinate, fetchedAt: Date())
    }

    private func get(_ url: URL) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw WeatherError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw WeatherError.badResponse("not HTTP") }
        if http.statusCode == 429 {
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
            throw WeatherError.rateLimited(retryAfter: RetrySchedule.rateLimitDelay(retryAfter: retryAfter))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WeatherError.server(status: http.statusCode, reason: Self.errorReason(data))
        }
        return data
    }

    /// At most `batchSize` points per request, in grid order.
    static func batches(_ points: [Coordinate]) -> [[Coordinate]] {
        stride(from: 0, to: points.count, by: batchSize).map { Array(points[$0..<min($0 + batchSize, points.count)]) }
    }

    // MARK: Decoding (pure, tested with fixtures)

    struct HourlyLocation: Decodable, Equatable, Sendable {
        struct Hourly: Decodable, Equatable, Sendable {
            var time: [Double]
            var wind_speed_10m: [Double?]
            var wind_direction_10m: [Double?]
            var cloud_cover_low: [Double?]
            var cloud_cover_mid: [Double?]
            var cloud_cover_high: [Double?]
            var precipitation: [Double?]
        }
        var hourly: Hourly
    }

    /// `{"error": true, "reason": "..."}` bodies.
    static func errorReason(_ data: Data) -> String? {
        struct Body: Decodable { var error: Bool?; var reason: String? }
        return (try? JSONDecoder().decode(Body.self, from: data)).flatMap { $0.error == true ? $0.reason : nil }
    }

    /// One location gives a JSON object, several an array in request order; accept both.
    static func decodeHourly(_ data: Data) throws -> [HourlyLocation] {
        if let reason = errorReason(data) { throw WeatherError.server(status: 200, reason: reason) }
        let decoder = JSONDecoder()
        if let many = try? decoder.decode([HourlyLocation].self, from: data) { return many }
        do {
            return [try decoder.decode(HourlyLocation.self, from: data)]
        } catch {
            throw WeatherError.badResponse("undecodable forecast: \(error)")
        }
    }

    /// Builds the field in grid order: u/v from speed and direction (rule 9), cloud cover ÷ 100, nulls
    /// filled from the 4-neighbourhood in the same hour (0 if none). Wind is converted before filling,
    /// so directions are never averaged.
    static func makeField(grid: RegionGrid, locations: [HourlyLocation], fetchedAt: Date) throws -> FieldForecast {
        guard locations.count == grid.points.count, let first = locations.first else {
            throw WeatherError.badResponse("\(locations.count) results for \(grid.points.count) points")
        }
        let times = first.hourly.time
        guard !times.isEmpty, locations.allSatisfy({ $0.hourly.time == times }) else {
            throw WeatherError.badResponse("locations disagree on the forecast hours")
        }
        let hours = times.count, count = grid.points.count
        func layer(_ value: (HourlyLocation.Hourly, Int) -> Double?) throws -> [Double?] {
            var out = [Double?](repeating: nil, count: hours * count)
            for (point, location) in locations.enumerated() {
                for hour in 0..<hours {
                    out[hour * count + point] = value(location.hourly, hour)
                }
            }
            return out
        }
        func at(_ array: [Double?], _ hour: Int) -> Double? { hour < array.count ? array[hour] : nil }
        let u = try layer { h, i in
            guard let s = at(h.wind_speed_10m, i), let d = at(h.wind_direction_10m, i) else { return nil }
            return WindMath.components(speed: s, fromDirection: d).u
        }
        let v = try layer { h, i in
            guard let s = at(h.wind_speed_10m, i), let d = at(h.wind_direction_10m, i) else { return nil }
            return WindMath.components(speed: s, fromDirection: d).v
        }
        let low = try layer { h, i in at(h.cloud_cover_low, i).map { $0 / 100 } }
        let mid = try layer { h, i in at(h.cloud_cover_mid, i).map { $0 / 100 } }
        let high = try layer { h, i in at(h.cloud_cover_high, i).map { $0 / 100 } }
        let rain = try layer { h, i in at(h.precipitation, i) }
        func filled(_ values: [Double?]) -> [Float] {
            fillNulls(values, columns: grid.columns, rows: grid.rows, hours: hours).map(Float.init)
        }
        return FieldForecast(grid: grid, times: times.map { Date(timeIntervalSince1970: $0) },
                             windU: filled(u), windV: filled(v), cloudLow: filled(low), cloudMid: filled(mid),
                             cloudHigh: filled(high), precipitation: filled(rain), fetchedAt: fetchedAt)
    }

    /// Each null becomes the mean of its non-null 4-neighbours in the same hour, or 0 if there are none.
    /// Neighbours are read from the original values, so the result does not depend on scan order.
    static func fillNulls(_ values: [Double?], columns: Int, rows: Int, hours: Int) -> [Double] {
        var out = values.map { $0 ?? 0 }
        let size = columns * rows
        for hour in 0..<hours {
            for row in 0..<rows {
                for column in 0..<columns {
                    let index = hour * size + row * columns + column
                    guard values[index] == nil else { continue }
                    let neighbours = [(column - 1, row), (column + 1, row), (column, row - 1), (column, row + 1)]
                        .filter { $0.0 >= 0 && $0.0 < columns && $0.1 >= 0 && $0.1 < rows }
                        .compactMap { values[hour * size + $0.1 * columns + $0.0] }
                    out[index] = neighbours.isEmpty ? 0 : neighbours.reduce(0, +) / Double(neighbours.count)
                }
            }
        }
        return out
    }

    static func decodePoint(_ data: Data, coordinate: Coordinate, fetchedAt: Date) throws -> PointForecast {
        if let reason = errorReason(data) { throw WeatherError.server(status: 200, reason: reason) }
        struct Body: Decodable {
            struct Current: Decodable {
                var time: Double
                var temperature_2m: Double?
                var relative_humidity_2m: Double?
                var surface_pressure: Double?
                var wind_speed_10m: Double?
                var wind_direction_10m: Double?
                var cloud_cover: Double?
                var precipitation: Double?
                var is_day: Int?
            }
            var current: Current
        }
        let c: Body.Current
        do {
            c = try JSONDecoder().decode(Body.self, from: data).current
        } catch {
            throw WeatherError.badResponse("undecodable point forecast: \(error)")
        }
        return PointForecast(coordinate: coordinate, time: Date(timeIntervalSince1970: c.time),
                             temperature: c.temperature_2m ?? 0, relativeHumidity: c.relative_humidity_2m ?? 0,
                             surfacePressure: c.surface_pressure ?? 0, windSpeed: c.wind_speed_10m ?? 0,
                             windDirection: c.wind_direction_10m ?? 0, cloudCover: (c.cloud_cover ?? 0) / 100,
                             precipitation: c.precipitation ?? 0, isDay: (c.is_day ?? 1) == 1, fetchedAt: fetchedAt)
    }
}
