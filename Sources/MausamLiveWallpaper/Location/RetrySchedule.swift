import Foundation

/// Retry timing shared by geocoding and weather fetches (docs/weather-data.md, Schedule).
enum RetrySchedule {
    /// After failure number `attempt` (0-based): 1, 2, 4, 8, 16 minutes, then the normal interval.
    static func delay(afterFailure attempt: Int, normalInterval: TimeInterval) -> TimeInterval {
        attempt < 5 ? 60 * pow(2, Double(attempt)) : normalInterval
    }

    /// HTTP 429: `Retry-After` seconds when given, otherwise one hour.
    static func rateLimitDelay(retryAfter: String?) -> TimeInterval {
        retryAfter.flatMap(TimeInterval.init).map { max($0, 1) } ?? 3600
    }
}
