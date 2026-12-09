import Foundation
import Testing
@testable import MausamLiveWallpaper

/// A provider that fails a set number of times, then succeeds; counts calls.
actor FakeWeatherProvider: WeatherProvider {
    var failuresLeft: Int
    var failure: WeatherError
    private(set) var fieldCalls = 0

    init(failures: Int = 0, failure: WeatherError = .network("down")) {
        failuresLeft = failures
        self.failure = failure
    }

    func fetchField(grid: RegionGrid) async throws -> FieldForecast {
        fieldCalls += 1
        if failuresLeft > 0 {
            failuresLeft -= 1
            throw failure
        }
        let n = grid.points.count
        return FieldForecast(grid: grid, times: [Date()], windU: .init(repeating: 1, count: n), windV: .init(repeating: 0, count: n),
                             cloudLow: .init(repeating: 0, count: n), cloudMid: .init(repeating: 0, count: n),
                             cloudHigh: .init(repeating: 0, count: n), precipitation: .init(repeating: 0, count: n), fetchedAt: Date())
    }

    func fetchPoint(_ coordinate: Coordinate) async throws -> PointForecast {
        throw WeatherError.badResponse("not used")
    }
}

extension WeatherScheduler.Status {
    var isOK: Bool {
        if case .ok = self { true } else { false }
    }
}

@MainActor @Suite struct WeatherSchedulerTests {
    let region = RegionMath.makeRegion(around: Coordinate(latitude: 13, longitude: 78), width: 8, aspect: 2, spacing: 1)

    private func cache() -> WeatherCache {
        WeatherCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("sched-\(UUID().uuidString)"))
    }

    /// Polls for up to 2 s; records a failure at the caller on timeout.
    private func waitFor(_ condition: @MainActor () async -> Bool,
                         sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for condition", sourceLocation: sourceLocation)
    }

    @Test func fetchesAtOnceWithoutCacheAndStores() async {
        let provider = FakeWeatherProvider()
        let store = cache()
        let scheduler = WeatherScheduler(provider: provider, cache: store)
        var received: [FieldForecast] = []
        scheduler.onField = { received.append($0) }
        scheduler.start(.init(region: region, refreshInterval: 3600, pointCoordinate: nil))
        await waitFor { !received.isEmpty }
        #expect(received.count == 1)
        #expect(await provider.fieldCalls == 1)
        #expect(await store.field(for: region) != nil)
        #expect(scheduler.status.isOK, "status \(scheduler.status)")
        scheduler.stop()
    }

    @Test func retriesWithBackoffThenRecovers() async {
        let provider = FakeWeatherProvider(failures: 3)
        var delays: [Int] = []
        let scheduler = WeatherScheduler(provider: provider, cache: cache()) { failures, _ in
            delays.append(failures)
            return 0.01
        }
        var received = 0
        scheduler.onField = { _ in received += 1 }
        scheduler.start(.init(region: region, refreshInterval: 3600, pointCoordinate: nil))
        await waitFor { received == 1 }
        #expect(await provider.fieldCalls == 4)
        #expect(delays == [0, 1, 2])  // 1, 2, 4 minutes in the real schedule
        scheduler.stop()
    }

    @Test func freshCacheIsUsedWithoutFetching() async throws {
        let store = cache()
        let warm = WeatherScheduler(provider: FakeWeatherProvider(), cache: store)
        var first = 0
        warm.onField = { _ in first += 1 }
        warm.start(.init(region: region, refreshInterval: 3600, pointCoordinate: nil))
        await waitFor { first == 1 }
        warm.stop()

        let provider = FakeWeatherProvider()
        let scheduler = WeatherScheduler(provider: provider, cache: store)
        var received = 0
        scheduler.onField = { _ in received += 1 }
        scheduler.start(.init(region: region, refreshInterval: 3600, pointCoordinate: nil))
        await waitFor { received == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(received == 1)                       // the cached field, at once
        #expect(await provider.fieldCalls == 0)      // not due for an hour
        scheduler.stop()
    }

    @Test func rateLimitWaitsForRetryAfter() async {
        let provider = FakeWeatherProvider(failures: 1, failure: .rateLimited(retryAfter: 0.05))
        var usedBackoff = false
        let scheduler = WeatherScheduler(provider: provider, cache: cache()) { _, _ in
            usedBackoff = true
            return 60
        }
        var received = 0
        scheduler.onField = { _ in received += 1 }
        scheduler.start(.init(region: region, refreshInterval: 3600, pointCoordinate: nil))
        await waitFor { received == 1 }
        #expect(received == 1)
        #expect(!usedBackoff)
        scheduler.stop()
    }

    /// (seconds since the last success or nil for never, expected delay) with a 2 h interval.
    @Test(arguments: [(nil, 0), (3600, 3600), (9000, 0)] as [(TimeInterval?, TimeInterval)])
    func dueDelay(sinceSuccess: TimeInterval?, expected: TimeInterval) {
        let now = Date(timeIntervalSince1970: 10_000)
        let lastSuccess = sinceSuccess.map { now.addingTimeInterval(-$0) }
        #expect(WeatherScheduler.delayUntilDue(lastSuccess: lastSuccess, now: now, interval: 7200) == expected)
    }

    @Test(arguments: [(20, "just now"), (40 * 60, "40 min ago"), (5 * 3600, "5 h ago")] as [(TimeInterval, String)])
    func ageText(secondsAgo: TimeInterval, expected: String) {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(WeatherStatusText.age(of: now.addingTimeInterval(-secondsAgo), now: now) == expected)
    }

    @Test func statusLineText() {
        let now = Date(timeIntervalSince1970: 100_000)
        func line(_ status: WeatherScheduler.Status) -> String {
            WeatherStatusText.line(place: "Bengaluru", status: status, now: now)
        }
        #expect(line(.ok(updated: now.addingTimeInterval(-2400))) == "Bengaluru · updated 40 min ago")
        #expect(line(.failed(lastUpdated: now.addingTimeInterval(-18_000))) == "Offline · last updated 5 h ago")
        #expect(line(.fetching) == "Updating weather…")
    }
}
