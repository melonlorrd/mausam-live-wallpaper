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

@MainActor @Suite struct WeatherSchedulerTests {
    let region = RegionMath.makeRegion(around: Coordinate(latitude: 13, longitude: 78), width: 8, aspect: 2, spacing: 1)

    private func cache() -> WeatherCache {
        WeatherCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("sched-\(UUID().uuidString)"))
    }

    private func waitFor(_ condition: @MainActor () async -> Bool) async {
        for _ in 0..<200 where !(await condition()) { try? await Task.sleep(for: .milliseconds(10)) }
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
        if case .ok = scheduler.status {} else { Issue.record("status \(scheduler.status)") }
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
        #expect(received == 1 && !usedBackoff)
        scheduler.stop()
    }

    @Test func dueDelay() {
        let now = Date(timeIntervalSince1970: 10_000)
        #expect(WeatherScheduler.delayUntilDue(lastSuccess: nil, now: now, interval: 7200) == 0)
        #expect(WeatherScheduler.delayUntilDue(lastSuccess: now.addingTimeInterval(-3600), now: now, interval: 7200) == 3600)
        #expect(WeatherScheduler.delayUntilDue(lastSuccess: now.addingTimeInterval(-9000), now: now, interval: 7200) == 0)
    }

    @Test func statusLineText() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(WeatherStatusText.age(of: now.addingTimeInterval(-20), now: now) == "just now")
        #expect(WeatherStatusText.age(of: now.addingTimeInterval(-40 * 60), now: now) == "40 min ago")
        #expect(WeatherStatusText.age(of: now.addingTimeInterval(-5 * 3600), now: now) == "5 h ago")
        #expect(WeatherStatusText.line(place: "Bengaluru", status: .ok(updated: now.addingTimeInterval(-2400)), now: now)
                == "Bengaluru · updated 40 min ago")
        #expect(WeatherStatusText.line(place: "Bengaluru", status: .failed(lastUpdated: now.addingTimeInterval(-18_000)), now: now)
                == "Offline · last updated 5 h ago")
        #expect(WeatherStatusText.line(place: "Bengaluru", status: .fetching, now: now) == "Updating weather…")
    }
}
