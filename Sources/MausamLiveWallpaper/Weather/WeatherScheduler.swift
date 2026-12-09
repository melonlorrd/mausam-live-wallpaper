import Foundation
import os

/// The single fetch loop (docs/weather-data.md, Schedule): cache first, then fetch when due, retrying with
/// backoff. Runs on the main actor between awaits; network and disk work happen in the provider and the
/// cache actor, never in rendering code.
@MainActor
final class WeatherScheduler {
    struct Settings: Equatable, Sendable {
        var region: Region
        var refreshInterval: TimeInterval
        /// Point forecasts only with the overlay (snapped location).
        var pointCoordinate: Coordinate?
    }

    enum Status: Equatable, Sendable {
        case idle
        case fetching
        case ok(updated: Date)
        case failed(lastUpdated: Date?)
    }

    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "weather")
    private let provider: WeatherProvider
    private let cache: WeatherCache
    private let retryDelay: @MainActor (_ failures: Int, _ normal: TimeInterval) -> TimeInterval
    private var loop: Task<Void, Never>?
    private var settings: Settings?
    private var lastSuccess: Date?
    private(set) var status: Status = .idle { didSet { if status != oldValue { onStatusChange?() } } }

    /// A field for the current region, from the cache at once or from a fetch.
    var onField: ((FieldForecast) -> Void)?
    var onPoint: ((PointForecast) -> Void)?
    var onStatusChange: (() -> Void)?

    init(provider: WeatherProvider, cache: WeatherCache,
         retryDelay: @escaping @MainActor (Int, TimeInterval) -> TimeInterval = {
             RetrySchedule.delay(afterFailure: $0, normalInterval: $1)
         }) {
        self.provider = provider
        self.cache = cache
        self.retryDelay = retryDelay
    }

    /// Cancels and restarts the loop for new settings (a new region fetches at once unless cached and fresh).
    func start(_ newSettings: Settings) {
        guard newSettings != settings || loop == nil else { return }
        let regionChanged = newSettings.region != settings?.region
        settings = newSettings
        if regionChanged { lastSuccess = nil }
        loop?.cancel()
        loop = Task { [weak self] in await self?.run(newSettings, loadCache: regionChanged) }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// Wake or network restored: fetch now if the last success is older than the interval.
    func fetchIfOverdue() {
        guard let settings,
              Self.delayUntilDue(lastSuccess: lastSuccess, now: Date(), interval: settings.refreshInterval) == 0
        else { return }
        logger.info("Fetch after wake or network change")
        loop?.cancel()
        loop = Task { [weak self] in await self?.run(settings, loadCache: false) }
    }

    /// Seconds until the next fetch: now if never fetched, else one interval after the last success.
    nonisolated static func delayUntilDue(lastSuccess: Date?, now: Date, interval: TimeInterval) -> TimeInterval {
        guard let lastSuccess else { return 0 }
        return max(lastSuccess.addingTimeInterval(interval).timeIntervalSince(now), 0)
    }

    /// The cached point when it is for this coordinate; a point-only fetch when the field is not due yet but
    /// the point is missing or older than the interval (the overlay was just switched on). When the field
    /// is due, the loop fetches both.
    private func refreshPointIfNeeded(_ coordinate: Coordinate, settings: Settings) async {
        let cached = await cache.latestPoint().flatMap { $0.coordinate == coordinate ? $0 : nil }
        if let cached { onPoint?(cached) }
        let fieldDue = Self.delayUntilDue(lastSuccess: lastSuccess, now: Date(), interval: settings.refreshInterval) == 0
        let pointDue = cached.map { Date().timeIntervalSince($0.fetchedAt) >= settings.refreshInterval } ?? true
        guard !fieldDue, pointDue else { return }
        do {
            let point = try await provider.fetchPoint(coordinate)
            guard !Task.isCancelled else { return }
            await cache.store(point)
            onPoint?(point)
            DevConsole.write("weather: fetched point forecast")
        } catch {
            // The next field fetch retries it.
            logger.error("Point fetch failed (\(String(describing: error), privacy: .public))")
        }
    }

    private func run(_ settings: Settings, loadCache: Bool) async {
        if loadCache, let cached = await cache.field(for: settings.region) {
            guard !Task.isCancelled else { return }
            lastSuccess = cached.fetchedAt
            status = .ok(updated: cached.fetchedAt)
            logger.info("Using cached field from \(cached.fetchedAt, privacy: .public)")
            DevConsole.write("weather: cached field from \(cached.fetchedAt)")
            onField?(cached)
        }
        if let coordinate = settings.pointCoordinate {
            await refreshPointIfNeeded(coordinate, settings: settings)
            guard !Task.isCancelled else { return }
        }
        var failures = 0
        while !Task.isCancelled {
            let wait = Self.delayUntilDue(lastSuccess: lastSuccess, now: Date(), interval: settings.refreshInterval)
            if wait > 0 {
                DevConsole.write(String(format: "weather: next fetch in %.0f s", wait))
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
            }
            status = .fetching
            do {
                let field = try await provider.fetchField(grid: RegionMath.makeGrid(for: settings.region))
                guard !Task.isCancelled else { return }
                await cache.store(field)
                if let coordinate = settings.pointCoordinate {
                    let point = try await provider.fetchPoint(coordinate)
                    await cache.store(point)
                    onPoint?(point)
                }
                guard !Task.isCancelled else { return }
                failures = 0
                lastSuccess = field.fetchedAt
                status = .ok(updated: field.fetchedAt)
                logger.info("Fetched \(field.grid.points.count) points x \(field.times.count) hours")
                DevConsole.write("weather: fetched \(field.grid.points.count) points x \(field.times.count) hours")
                onField?(field)
            } catch {
                guard !Task.isCancelled else { return }
                let delay: TimeInterval
                if case WeatherError.rateLimited(let retryAfter) = error {
                    delay = retryAfter
                } else {
                    delay = retryDelay(failures, settings.refreshInterval)
                }
                failures += 1
                status = .failed(lastUpdated: lastSuccess)
                logger.error("Fetch failed (\(String(describing: error), privacy: .public)); retry in \(Int(delay)) s")
                DevConsole.write("weather: fetch failed (\(error)); retry in \(Int(delay)) s")
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }
}

/// `--dev` "Simulate offline": every request fails like a lost network, to exercise the retry path
/// without turning the network off.
final class SwitchableProvider: WeatherProvider, @unchecked Sendable {
    private let base: WeatherProvider
    private let lock = NSLock()
    private var _offline = false
    var offline: Bool {
        get { lock.withLock { _offline } }
        set { lock.withLock { _offline = newValue } }
    }

    init(_ base: WeatherProvider) { self.base = base }

    func fetchField(grid: RegionGrid) async throws -> FieldForecast {
        if offline { throw WeatherError.network("simulated offline") }
        return try await base.fetchField(grid: grid)
    }

    func fetchPoint(_ coordinate: Coordinate) async throws -> PointForecast {
        if offline { throw WeatherError.network("simulated offline") }
        return try await base.fetchPoint(coordinate)
    }
}

/// Status line text for weather (docs/app-and-settings.md, Menu bar).
enum WeatherStatusText {
    /// "just now", "40 min ago", "5 h ago", "2 days ago".
    static func age(of date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        if hours < 48 { return "\(hours) h ago" }
        return "\(hours / 24) days ago"
    }

    static func line(place: String, status: WeatherScheduler.Status, now: Date) -> String {
        switch status {
        case .idle: return place
        case .fetching: return "Updating weather…"
        case .ok(let updated): return "\(place) · updated \(age(of: updated, now: now))"
        case .failed(let last): return last.map { "Offline · last updated \(age(of: $0, now: now))" } ?? "Offline · no weather yet"
        }
    }
}
