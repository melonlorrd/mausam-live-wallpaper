import Foundation
import Testing
@testable import MausamLiveWallpaper

/// docs/roadmap.md task 3.3: defaults, clamping, wrong types, unknown keys, comments and trailing
/// commas, `location` as null / string / object.
@Suite struct ConfigurationTests {
    private func parse(_ text: String) -> Result<ConfigParser.Parsed, ConfigParser.Failure> {
        ConfigParser.parse(Data(text.utf8))
    }

    private func config(_ text: String) throws -> ConfigParser.Parsed {
        try parse(text).get()
    }

    @Test func emptyObjectGivesDefaults() throws {
        let parsed = try config("{}")
        #expect(parsed.configuration == AppConfiguration())
        #expect(parsed.warnings.isEmpty)
    }

    @Test func valuesAreRead() throws {
        let parsed = try config("""
        { "quality": "high", "regionWidth": 30, "refreshHours": 3, "gridSpacing": 0.5,
          "showClouds": false, "showCoastlines": false, "showOverlay": true, "batterySaver": false,
          "mirrorSystemWallpaper": false }
        """)
        var expected = AppConfiguration()
        expected.quality = .high
        expected.regionWidth = 30
        expected.refreshHours = 3
        expected.gridSpacing = 0.5
        (expected.showClouds, expected.showCoastlines, expected.showOverlay) = (false, false, true)
        (expected.batterySaver, expected.mirrorSystemWallpaper) = (false, false)
        #expect(parsed.configuration == expected)
        #expect(parsed.warnings.isEmpty)
    }

    @Test func outOfRangeIsClamped() throws {
        let parsed = try config(#"{ "regionWidth": 200, "refreshHours": 0.1, "gridSpacing": 9 }"#)
        #expect(parsed.configuration.regionWidth == 60)
        #expect(parsed.configuration.refreshHours == 1)
        #expect(parsed.configuration.gridSpacing == 2)
        #expect(parsed.warnings.count == 3)
    }

    @Test func wrongTypesFallBackToDefaultsWithoutLosingOtherKeys() throws {
        let parsed = try config(#"{ "regionWidth": "wide", "showClouds": 1, "quality": "ultra", "refreshHours": 3 }"#)
        #expect(parsed.configuration.regionWidth == 24)
        #expect(parsed.configuration.showClouds == true)
        #expect(parsed.configuration.quality == .balanced)
        #expect(parsed.configuration.refreshHours == 3)  // the valid key still applies
        #expect(parsed.warnings.count == 3)
    }

    @Test func unknownKeysAreIgnoredWithAWarning() throws {
        let parsed = try config(#"{ "colour": "blue", "regionWidth": 20 }"#)
        #expect(parsed.configuration.regionWidth == 20)
        #expect(parsed.warnings == [#"Unknown key "colour" ignored"#])
    }

    @Test func commentsAndTrailingCommas() throws {
        let parsed = try config("""
        {
          // where the wallpaper is centred
          location: "Lisbon",   /* unquoted keys are JSON5 too */
          regionWidth: 20,
        }
        """)
        #expect(parsed.configuration.location == .name("Lisbon"))
        #expect(parsed.configuration.regionWidth == 20)
    }

    @Test func locationNullStringAndObject() throws {
        #expect(try config(#"{ "location": null }"#).configuration.location == .none)
        #expect(try config(#"{ "location": "  Bengaluru  " }"#).configuration.location == .name("Bengaluru"))
        #expect(try config(#"{ "location": { "latitude": 12.97, "longitude": 77.59, "name": "Home" } }"#).configuration.location
                == .coordinate(Coordinate(latitude: 12.97, longitude: 77.59), name: "Home"))
        #expect(try config(#"{ "location": { "latitude": -33.87, "longitude": 151.21 } }"#).configuration.location
                == .coordinate(Coordinate(latitude: -33.87, longitude: 151.21), name: nil))
    }

    @Test func invalidLocationsBecomeNoLocationWithAWarning() throws {
        for text in [#"{ "location": "X" }"#, #"{ "location": { "latitude": 95, "longitude": 0 } }"#,
                     #"{ "location": { "latitude": 10 } }"#, #"{ "location": 42 }"#] {
            let parsed = try config(text)
            #expect(parsed.configuration.location == .none)
            #expect(parsed.warnings.count == 1)
        }
    }

    @Test func unparsableFileReportsTheLine() {
        let result = parse("{\n  \"regionWidth\": 20,\n  \"quality\": high\n}")
        guard case .failure(.unparsable(let line, _)) = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(line == 3)
    }

    @Test func bundledDefaultFileMatchesBuiltInDefaults() throws {
        let resources = try #require(ResourceLocator.locate(override: nil, executableURL: nil))
        let parsed = try ConfigParser.parse(Data(contentsOf: resources.appendingPathComponent("default-config.json"))).get()
        #expect(parsed.configuration == AppConfiguration())
        #expect(parsed.warnings.isEmpty)
    }

    @MainActor @Test func configPathFollowsXDG() {
        let home = URL(fileURLWithPath: "/Users/u")
        #expect(ConfigStore.configURL(environment: [:], home: home).path == "/Users/u/.config/mausam-live-wallpaper/config.json")
        #expect(ConfigStore.configURL(environment: ["XDG_CONFIG_HOME": "/x/cfg"], home: home).path
                == "/x/cfg/mausam-live-wallpaper/config.json")
        #expect(ConfigStore.configURL(environment: ["XDG_CONFIG_HOME": ""], home: home).path
                == "/Users/u/.config/mausam-live-wallpaper/config.json")
    }

    @MainActor @Test func coordinateText() {
        #expect(AppCoordinator.coordinateText(Coordinate(latitude: 12.97, longitude: 77.59)) == "12.97°N 77.59°E")
        #expect(AppCoordinator.coordinateText(Coordinate(latitude: -33.87, longitude: -9.14)) == "33.87°S 9.14°W")
    }

    @Test func topLevelMustBeAnObject() {
        guard case .failure = parse("[1, 2]") else {
            Issue.record("an array must not parse as a config")
            return
        }
    }
}
