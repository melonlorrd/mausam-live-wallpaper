import Foundation

/// Wind conventions (docs/weather-data.md, rule 9): direction is where the wind comes FROM, clockwise
/// from north. Interpolate u/v, never angles.
enum WindMath {
    static func components(speed: Double, fromDirection degrees: Double) -> (u: Double, v: Double) {
        let r = degrees * .pi / 180
        return (-speed * sin(r), -speed * cos(r))
    }
}

struct FieldFrame: Sendable, Equatable {
    var index0: Int
    var index1: Int
    var blend: Float              // 0 at index0, 1 at index1
    var isStale: Bool
}

/// Which two forecast hours to show now (docs/weather-data.md, Time selection).
enum FieldTiming {
    static func frame(for date: Date, times: [Date]) -> FieldFrame? {
        guard let first = times.first, let last = times.last else { return nil }
        if date < first { return FieldFrame(index0: 0, index1: 0, blend: 0, isStale: false) }
        if date >= last { return FieldFrame(index0: times.count - 1, index1: times.count - 1, blend: 0, isStale: true) }
        // Last index with times[i] <= date; times are ascending and date < last, so index0 + 1 exists.
        let index0 = (times.lastIndex { $0 <= date }) ?? 0
        let span = times[index0 + 1].timeIntervalSince(times[index0])
        let blend = span > 0 ? Float(date.timeIntervalSince(times[index0]) / span) : 0
        return FieldFrame(index0: index0, index1: index0 + 1, blend: blend, isStale: false)
    }
}

/// Keeps Open-Meteo usage at most 6,000 calls a day, 60% of the free tier (docs/weather-data.md,
/// Request budget; rule 10). Each location in a request counts as one call.
enum RequestBudget {
    static let limit = 6_000
    static let maximumRefreshHours = 3.0
    static let coarserSpacings = [1.5, 2.0]

    struct Plan: Equatable, Sendable {
        var refreshHours: Double
        var spacing: Double
        var points: Int
        var callsPerDay: Int
    }

    static func points(width: Double, aspect: Double, spacing: Double) -> Int {
        let size = RegionMath.size(width: width, spacing: spacing, aspect: aspect)
        let columns = Int((size.width / spacing).rounded()) + 3
        let rows = Int((size.height / spacing).rounded()) + 3
        return columns * rows
    }

    /// `points × (24 / refreshHours) + (overlay ? 24 / refreshHours : 0)`, rounded up (ignoring float noise).
    static func callsPerDay(points: Int, refreshHours: Double, overlay: Bool) -> Int {
        let fetchesPerDay = 24 / refreshHours
        return Int((Double(points + (overlay ? 1 : 0)) * fetchesPerDay - 1e-6).rounded(.up))
    }

    /// The configured settings when they fit; otherwise first a longer refresh interval (the shortest that
    /// fits, up to 3 h), then at 3 h a coarser grid (1.5°, then 2°). Never fetches more often than configured.
    static func plan(width: Double, aspect: Double, spacing: Double, refreshHours: Double, overlay: Bool) -> Plan {
        let candidates = [spacing] + coarserSpacings.filter { $0 > spacing }
        var last: Plan?
        for s in candidates {
            let n = points(width: width, aspect: aspect, spacing: s)
            let needed = 24 * Double(n + (overlay ? 1 : 0)) / Double(limit)   // hours that exactly fit
            // At the configured spacing the interval grows only as far as needed; once the grid has to be
            // coarsened the interval is already at its maximum.
            let hours = s == spacing
                ? min(max(refreshHours, needed), maximumRefreshHours)
                : max(refreshHours, maximumRefreshHours)
            let plan = Plan(refreshHours: hours, spacing: s, points: n,
                            callsPerDay: callsPerDay(points: n, refreshHours: hours, overlay: overlay))
            if plan.callsPerDay <= limit { return plan }
            last = plan
        }
        // Even 2° at 3 h does not fit (wide regions on tall displays, e.g. W = 60 at 4:3; the spec allows no
        // coarser grid): fetch less often than every 3 h instead.
        guard let coarsest = last else { return Plan(refreshHours: refreshHours, spacing: spacing, points: 0, callsPerDay: 0) }
        let hours = 24 * Double(coarsest.points + (overlay ? 1 : 0)) / Double(limit)
        return Plan(refreshHours: hours, spacing: coarsest.spacing, points: coarsest.points,
                    callsPerDay: callsPerDay(points: coarsest.points, refreshHours: hours, overlay: overlay))
    }
}
