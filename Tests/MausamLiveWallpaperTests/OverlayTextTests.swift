import Foundation
import Testing
@testable import MausamLiveWallpaper

/// Overlay text (docs/visual-design.md, Overlay).
@Suite struct OverlayTextTests {
    private let point = PointForecast(coordinate: Coordinate(latitude: 13, longitude: 77.5), time: Date(timeIntervalSince1970: 0),
                                      temperature: 24.4, relativeHumidity: 60, surfacePressure: 910, windSpeed: 3.43,
                                      windDirection: 225, cloudCover: 0.4, precipitation: 0, isDay: true,
                                      fetchedAt: Date(timeIntervalSince1970: 0))

    @Test func arrowPointsWhereTheWindBlowsTo() {
        #expect(OverlayText.arrow(fromDirection: 0) == "↓")    // from the north, blowing south
        #expect(OverlayText.arrow(fromDirection: 90) == "←")   // from the east
        #expect(OverlayText.arrow(fromDirection: 225) == "↗")  // from the south-west
        #expect(OverlayText.arrow(fromDirection: 350) == "↓")
        #expect(OverlayText.arrow(fromDirection: 158) == "↑")  // rounds to the nearest of eight
    }

    @Test func unitsFollowTheLocale() {
        // Formatters use no-break spaces in some locales.
        func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ") }
        #expect(plain(OverlayText.weatherLine(point, locale: Locale(identifier: "de_DE"))) == "24 °C  ·  ↗ 12,3 km/h  ·  Clouds 40 %")
        #expect(plain(OverlayText.weatherLine(point, locale: Locale(identifier: "en_US"))) == "76°  ·  ↗ 7.7 mph  ·  Clouds 40%")
    }

    @Test func statusLineShowsAgeAndStaysAttributedOffline() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(OverlayText.statusLine(.ok(updated: now.addingTimeInterval(-40 * 60)), now: now)
                == "Updated 40 min ago  ·  Weather data by Open-Meteo.com")
        #expect(OverlayText.statusLine(.failed(lastUpdated: now.addingTimeInterval(-5 * 3600)), now: now)
                == "Offline · last updated 5 h ago  ·  Weather data by Open-Meteo.com")
        #expect(OverlayText.statusLine(.failed(lastUpdated: nil), now: now).hasPrefix("Offline · no weather yet"))
    }

    @Test func weatherLineWaitsForAPointForecast() {
        let lines = OverlayText.lines(place: "Bengaluru, Karnataka", point: nil, status: .fetching, now: Date())
        #expect(lines.place == "Bengaluru, Karnataka" && lines.weather == nil)
    }
}
