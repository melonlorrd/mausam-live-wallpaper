import Foundation

/// The `location` value from the config file.
enum LocationSetting: Sendable, Equatable {
    case none
    case name(String)
    case coordinate(Coordinate, name: String?)
}

/// Settings from `config.json` (docs/app-and-settings.md, Config file). Read-only for the app.
struct AppConfiguration: Sendable, Equatable {
    var location: LocationSetting = .none
    var quality: QualityLevel = .balanced
    var regionWidth: Double = 24      // clamped 8...60
    var refreshHours: Double = 2      // clamped 1...3
    var gridSpacing: Double = 1       // clamped 0.5...2
    var showClouds = true
    var showCoastlines = true
    var showOverlay = false
    var batterySaver = true
    var mirrorSystemWallpaper = true  // D31
}

/// Any JSON value, so each key can be checked on its own: a wrong type for one key never loses the others.
enum JSONValue: Decodable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }
}

/// Tolerant parsing (docs/app-and-settings.md, Parsing). Pure, so every rule is unit-tested.
enum ConfigParser {
    struct Parsed: Equatable, Sendable {
        var configuration: AppConfiguration
        var warnings: [String]
    }

    enum Failure: Error, Equatable, Sendable {
        /// The whole file is unparsable; `line` when the decoder reports one.
        case unparsable(line: Int?, message: String)
    }

    static let knownKeys: Set<String> = [
        "location", "quality", "regionWidth", "refreshHours", "gridSpacing",
        "showClouds", "showCoastlines", "showOverlay", "batterySaver", "mirrorSystemWallpaper",
    ]

    static func parse(_ data: Data) -> Result<Parsed, Failure> {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let root: JSONValue
        do {
            root = try decoder.decode(JSONValue.self, from: data)
        } catch {
            return .failure(.unparsable(line: lineNumber(in: error), message: describe(error)))
        }
        guard case .object(let values) = root else {
            return .failure(.unparsable(line: nil, message: "the file must contain one { ... } object"))
        }
        return .success(validate(values))
    }

    static func validate(_ values: [String: JSONValue]) -> Parsed {
        var config = AppConfiguration()
        var warnings: [String] = []
        for key in values.keys.sorted() where !knownKeys.contains(key) {
            warnings.append("Unknown key \"\(key)\" ignored")
        }

        func number(_ key: String, _ range: ClosedRange<Double>, default value: Double) -> Double {
            guard let raw = values[key] else { return value }
            guard case .number(let n) = raw, n.isFinite else {
                warnings.append("\"\(key)\" must be a number; using \(value)")
                return value
            }
            let clamped = min(max(n, range.lowerBound), range.upperBound)
            if clamped != n { warnings.append("\"\(key)\" \(n) is outside \(range.lowerBound)–\(range.upperBound); using \(clamped)") }
            return clamped
        }
        func bool(_ key: String, default value: Bool) -> Bool {
            guard let raw = values[key] else { return value }
            guard case .bool(let b) = raw else {
                warnings.append("\"\(key)\" must be true or false; using \(value)")
                return value
            }
            return b
        }

        config.regionWidth = number("regionWidth", 8...60, default: config.regionWidth)
        config.refreshHours = number("refreshHours", 1...3, default: config.refreshHours)
        config.gridSpacing = number("gridSpacing", 0.5...2, default: config.gridSpacing)
        config.showClouds = bool("showClouds", default: config.showClouds)
        config.showCoastlines = bool("showCoastlines", default: config.showCoastlines)
        config.showOverlay = bool("showOverlay", default: config.showOverlay)
        config.batterySaver = bool("batterySaver", default: config.batterySaver)
        config.mirrorSystemWallpaper = bool("mirrorSystemWallpaper", default: config.mirrorSystemWallpaper)

        if let raw = values["quality"] {
            if case .string(let s) = raw, let quality = QualityLevel(rawValue: s) {
                config.quality = quality
            } else {
                warnings.append("\"quality\" must be \"low\", \"balanced\" or \"high\"; using \"balanced\"")
            }
        }
        if let raw = values["location"] {
            let (location, warning) = parseLocation(raw)
            config.location = location
            if let warning { warnings.append(warning) }
        }
        return Parsed(configuration: config, warnings: warnings)
    }

    /// null, a place name (2–100 characters) or `{ latitude, longitude, name? }`; anything else is no location.
    static func parseLocation(_ raw: JSONValue) -> (LocationSetting, String?) {
        switch raw {
        case .null:
            return (.none, nil)
        case .string(let text):
            let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...100).contains(name.count) else {
                return (.none, "\"location\" must be 2–100 characters; no location set")
            }
            return (.name(name), nil)
        case .object(let object):
            guard case .number(let lat)? = object["latitude"], case .number(let lon)? = object["longitude"],
                  (-90...90).contains(lat), (-180...180).contains(lon) else {
                return (.none, "\"location\" needs latitude -90…90 and longitude -180…180; no location set")
            }
            var name: String?
            if case .string(let text)? = object["name"] {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                name = trimmed.isEmpty ? nil : trimmed
            }
            return (.coordinate(Coordinate(latitude: lat, longitude: lon), name: name), nil)
        default:
            return (.none, "\"location\" must be null, a place name or { latitude, longitude }; no location set")
        }
    }

    /// Foundation reports JSON errors as "... around line 4, column 2."
    static func lineNumber(in error: Error) -> Int? {
        let text = describe(error)
        guard let range = text.range(of: #"line (\d+)"#, options: .regularExpression) else { return nil }
        return Int(text[range].dropFirst(5))
    }

    private static func describe(_ error: Error) -> String {
        if case DecodingError.dataCorrupted(let context) = error {
            let underlying = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return underlying ?? context.debugDescription
        }
        return String(describing: error)
    }
}
