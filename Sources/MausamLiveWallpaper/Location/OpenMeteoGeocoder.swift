import Foundation

protocol Geocoding: Sendable {
    func search(_ query: String) async throws -> [GeocodingResult]
}

struct GeocodingResult: Codable, Sendable, Hashable {
    var name: String
    var admin1: String?
    var country: String?
    var coordinate: Coordinate
}

enum GeocodingError: Error, Equatable, Sendable {
    case network(String)
    case rateLimited(retryAfter: TimeInterval)
    case server(status: Int, reason: String?)
    case badResponse
}

/// Open-Meteo geocoding (docs/location-and-regions.md, Geocoding API). Privacy (rule 7): the request
/// carries only the place name from the config, with a generic User-Agent and no cookies or cache.
struct OpenMeteoGeocoder: Geocoding {
    static let endpoint = URL(string: "https://geocoding-api.open-meteo.com/v1/search")

    private let session: URLSession

    init(session: URLSession = OpenMeteoGeocoder.makeSession()) {
        self.session = session
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.httpAdditionalHeaders = ["User-Agent": AppInfo.executableName]
        return URLSession(configuration: configuration)
    }

    static func requestURL(for query: String) -> URL? {
        guard let endpoint, var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components.url
    }

    func search(_ query: String) async throws -> [GeocodingResult] {
        guard let url = Self.requestURL(for: query) else { throw GeocodingError.badResponse }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw GeocodingError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw GeocodingError.badResponse }
        if http.statusCode == 429 {
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
            throw GeocodingError.rateLimited(retryAfter: RetrySchedule.rateLimitDelay(retryAfter: retryAfter))
        }
        return try Self.decode(data, status: http.statusCode)
    }

    private struct Response: Decodable {
        struct Result: Decodable {
            var name: String
            var latitude: Double
            var longitude: Double
            var country: String?
            var admin1: String?
        }
        var results: [Result]?
        var error: Bool?
        var reason: String?
    }

    /// `results` absent means nothing matched (an empty list, not an error).
    static func decode(_ data: Data, status: Int) throws -> [GeocodingResult] {
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            if (200..<300).contains(status) { throw GeocodingError.badResponse }
            throw GeocodingError.server(status: status, reason: nil)
        }
        if response.error == true || !(200..<300).contains(status) {
            throw GeocodingError.server(status: status, reason: response.reason)
        }
        return (response.results ?? []).map {
            GeocodingResult(name: $0.name, admin1: $0.admin1, country: $0.country,
                            coordinate: Coordinate(latitude: $0.latitude, longitude: $0.longitude))
        }
    }
}
