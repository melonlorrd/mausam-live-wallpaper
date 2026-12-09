import Foundation
import Testing
@testable import MausamLiveWallpaper

/// Recorded Open-Meteo responses in Fixtures/ (never the real API).
@Suite struct GeocodingTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func decodesAFoundPlace() throws {
        let results = try OpenMeteoGeocoder.decode(fixture("geocode-found"), status: 200)
        #expect(results == [GeocodingResult(name: "Bengaluru", admin1: "Karnataka", country: "India",
                                            coordinate: Coordinate(latitude: 12.97194, longitude: 77.59369))])
    }

    @Test func absentResultsMeansNotFound() throws {
        #expect(try OpenMeteoGeocoder.decode(fixture("geocode-not-found"), status: 200).isEmpty)
    }

    @Test func errorBodyIsAServerError() throws {
        #expect(throws: GeocodingError.server(status: 400, reason: "Parameter count must be between 1 and 100.")) {
            try OpenMeteoGeocoder.decode(fixture("geocode-error"), status: 400)
        }
        #expect(throws: GeocodingError.badResponse) {
            try OpenMeteoGeocoder.decode(Data("not json".utf8), status: 200)
        }
    }

    @Test func requestCarriesOnlyTheNameAndFixedParameters() throws {
        let url = try #require(OpenMeteoGeocoder.requestURL(for: "São Paulo & co"))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "geocoding-api.open-meteo.com")
        #expect(components.queryItems?.map(\.name) == ["name", "count", "language", "format"])
        #expect(components.queryItems?.first?.value == "São Paulo & co")
        #expect(url.absoluteString.contains("name=S%C3%A3o%20Paulo%20%26%20co"))
    }

    @Test func retrySchedule() {
        let delays = (0..<7).map { RetrySchedule.delay(afterFailure: $0, normalInterval: 7200) }
        #expect(delays == [60, 120, 240, 480, 960, 7200, 7200])
        #expect(RetrySchedule.rateLimitDelay(retryAfter: "30") == 30)
        #expect(RetrySchedule.rateLimitDelay(retryAfter: nil) == 3600)
        #expect(RetrySchedule.rateLimitDelay(retryAfter: "Wed, 21 Oct 2026 07:28:00 GMT") == 3600)
    }

    @Test func displayNameSkipsARepeatedRegion() {
        #expect(PlaceResolver.place(from: .lisbon).displayName == "Lisbon")
        #expect(PlaceResolver.place(from: .bengaluru).displayName == "Bengaluru, Karnataka")
    }
}

extension GeocodingResult {
    static let lisbon = GeocodingResult(name: "Lisbon", admin1: "Lisbon", country: "Portugal",
                                        coordinate: Coordinate(latitude: 38.72, longitude: -9.13))
    static let bengaluru = GeocodingResult(name: "Bengaluru", admin1: "Karnataka", country: "India",
                                           coordinate: Coordinate(latitude: 12.97, longitude: 77.59))
}

/// A geocoder that answers from a table and counts calls.
actor FakeGeocoder: Geocoding {
    var answers: [String: Result<[GeocodingResult], GeocodingError>]
    private(set) var calls: [String] = []

    init(_ answers: [String: Result<[GeocodingResult], GeocodingError>]) { self.answers = answers }

    func search(_ query: String) async throws -> [GeocodingResult] {
        calls.append(query)
        return try (answers[query] ?? .success([])).get()
    }

    func setAnswer(_ query: String, _ answer: Result<[GeocodingResult], GeocodingError>) { answers[query] = answer }
}

@MainActor @Suite struct PlaceResolverTests {
    let lisbon = GeocodingResult.lisbon

    private func cacheURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("geocode-\(UUID().uuidString).json")
    }

    @Test func coordinatesNeedNoLookup() async {
        let fake = FakeGeocoder([:])
        let resolver = PlaceResolver(geocoder: fake, cacheURL: cacheURL())
        let bengaluru = Coordinate(latitude: 12.97, longitude: 77.59)
        let result = await resolver.resolve(.coordinate(bengaluru, name: nil))
        #expect(result == .success(ResolvedPlace(displayName: "12.97°N 77.59°E", coordinate: bengaluru)))
        #expect(await fake.calls.isEmpty)
        #expect(await resolver.resolve(.none) == .failure(.notSet))
    }

    @Test func successIsCachedByExactStringAndSurvivesRestart() async {
        let url = cacheURL()
        let fake = FakeGeocoder(["Lisbon": .success([lisbon])])
        let first = PlaceResolver(geocoder: fake, cacheURL: url)
        #expect(await first.resolve(.name("Lisbon")) == .success(PlaceResolver.place(from: lisbon)))
        #expect(await first.resolve(.name("Lisbon")) == .success(PlaceResolver.place(from: lisbon)))
        #expect(await fake.calls == ["Lisbon"])  // second time from the cache
        // A new resolver (next launch) reads the cache from disk.
        let second = PlaceResolver(geocoder: fake, cacheURL: url)
        #expect(second.cached("Lisbon") == PlaceResolver.place(from: lisbon))
        #expect(second.cached("lisbon") == nil)  // exact string only
    }

    @Test func failuresAreNotCached() async {
        let fake = FakeGeocoder(["Lisbn": .success([]), "Lisbon": .failure(.network("offline"))])
        let resolver = PlaceResolver(geocoder: fake, cacheURL: cacheURL())
        #expect(await resolver.resolve(.name("Lisbn")) == .failure(.notFound("Lisbn")))
        #expect(await resolver.resolve(.name("Lisbon")) == .failure(.network))
        await fake.setAnswer("Lisbon", .success([lisbon]))
        #expect(await resolver.resolve(.name("Lisbon")) == .success(PlaceResolver.place(from: lisbon)))
        #expect(await fake.calls == ["Lisbn", "Lisbon", "Lisbon"])
    }

    @Test func rateLimitKeepsTheDelay() async {
        let fake = FakeGeocoder(["Lisbon": .failure(.rateLimited(retryAfter: 90))])
        let resolver = PlaceResolver(geocoder: fake, cacheURL: cacheURL())
        #expect(await resolver.resolve(.name("Lisbon")) == .failure(.network))
        #expect(resolver.rateLimitDelay == 90)
    }
}
