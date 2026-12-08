import Foundation

struct FieldForecast: Codable, Sendable, Equatable {
    var grid: RegionGrid
    var times: [Date]             // hourly, ascending, UTC
    // Each array has times.count * grid.points.count values, laid out [time][row][column].
    var windU: [Float]
    var windV: [Float]
    var cloudLow: [Float]         // 0–1
    var cloudMid: [Float]         // 0–1
    var cloudHigh: [Float]        // 0–1
    var precipitation: [Float]    // mm/h
    var fetchedAt: Date
}

struct PointForecast: Codable, Sendable, Equatable {
    var coordinate: Coordinate    // snapped
    var time: Date
    var temperature: Double       // °C
    var relativeHumidity: Double  // %
    var surfacePressure: Double   // hPa
    var windSpeed: Double         // m/s
    var windDirection: Double     // degrees, "from"
    var cloudCover: Double        // 0–1
    var precipitation: Double     // mm/h
    var isDay: Bool
    var fetchedAt: Date
}

protocol WeatherProvider: Sendable {
    func fetchField(grid: RegionGrid) async throws -> FieldForecast
    func fetchPoint(_ coordinate: Coordinate) async throws -> PointForecast
}

enum WeatherError: Error, Equatable, Sendable {
    case network(String)
    case rateLimited(retryAfter: TimeInterval)
    case server(status: Int, reason: String?)
    case badResponse(String)
}
