import Foundation
import Testing
@testable import MausamLiveWallpaper

/// docs/roadmap.md, Sun position tests (±1.5° tolerance).
@Suite struct SolarPositionTests {
    private func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    private func sun(_ lat: Double, _ lon: Double, _ utc: String) -> SolarPosition.Angles {
        SolarPosition.angles(at: date(utc), coordinate: Coordinate(latitude: lat, longitude: lon))
    }

    private let tolerance = 1.5

    @Test func equinoxNoonOverheadAtZeroZero() {
        #expect(sun(0, 0, "2025-03-20T12:07:00Z").elevation > 88 - tolerance)
    }

    @Test func tromsoPolarNight() {
        #expect(sun(69.65, 18.96, "2025-12-21T11:00:00Z").elevation < 0)
    }

    @Test func tromsoMidnightSun() {
        #expect(sun(69.65, 18.96, "2025-06-21T23:00:00Z").elevation > 0)
    }

    @Test func bengaluruJustBeforeSunrise() {
        let elevation = sun(12.97, 77.59, "2025-06-21T00:00:00Z").elevation
        #expect(elevation >= -10 - tolerance && elevation <= 0 + tolerance)
    }

    @Test func bengaluruNoonSunInTheNorth() {
        let angles = sun(12.97, 77.59, "2025-06-21T06:50:00Z")
        #expect(angles.elevation > 75 - tolerance)
        // Within 30° of north, either side of 0°/360°.
        let fromNorth = min(angles.azimuth, 360 - angles.azimuth)
        #expect(fromNorth < 30 + tolerance)
    }

    @Test func lisbonWinterNoonDueSouth() {
        #expect(abs(sun(38.72, -9.14, "2025-12-21T12:40:00Z").azimuth - 180) < 10 + tolerance)
    }

    @Test func azimuthIsClockwiseFromNorth() {
        // Morning sun at the equator on the equinox rises in the east (~90°), sets in the west (~270°).
        #expect(abs(sun(0, 0, "2025-03-20T07:00:00Z").azimuth - 90) < 10)
        #expect(abs(sun(0, 0, "2025-03-20T17:00:00Z").azimuth - 270) < 10)
    }
}
