import Foundation
import os

/// A location ready to use.
struct ResolvedPlace: Codable, Sendable, Equatable {
    var displayName: String       // "Bengaluru, Karnataka" or "12.97°N 77.59°E"
    var coordinate: Coordinate    // as given or as geocoded; snapped only when used for a region
    var country: String?          // geocoded places only; printed by `check`
}

enum PlaceError: Error, Equatable, Sendable { case notSet, notFound(String), network }

/// Turns the config `location` into a place (docs/location-and-regions.md, Where the location comes from):
/// coordinates directly, names from the cache, else the geocoder. Only successful lookups are cached.
@MainActor
final class PlaceResolver {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "location")
    private let geocoder: Geocoding
    private let cacheURL: URL
    private var cache: [String: ResolvedPlace]
    /// Set when the geocoder asked to back off (HTTP 429); seconds to wait.
    private(set) var rateLimitDelay: TimeInterval?

    init(geocoder: Geocoding = OpenMeteoGeocoder(),
         cacheURL: URL = AppPaths.cacheDirectory.appendingPathComponent("geocode.json")) {
        self.geocoder = geocoder
        self.cacheURL = cacheURL
        cache = (try? Data(contentsOf: cacheURL)).flatMap { try? JSONDecoder().decode([String: ResolvedPlace].self, from: $0) } ?? [:]
    }

    /// A cached result for this exact string, without going online.
    func cached(_ name: String) -> ResolvedPlace? { cache[name] }

    func resolve(_ setting: LocationSetting) async -> Result<ResolvedPlace, PlaceError> {
        rateLimitDelay = nil
        switch setting {
        case .none:
            return .failure(.notSet)
        case .coordinate(let coordinate, let name):
            return .success(ResolvedPlace(displayName: name ?? AppCoordinator.coordinateText(coordinate), coordinate: coordinate))
        case .name(let name):
            if let hit = cache[name] { return .success(hit) }
            do {
                guard let first = try await geocoder.search(name).first else {
                    logger.info("No place found for the configured name")
                    return .failure(.notFound(name))
                }
                let place = Self.place(from: first)
                cache[name] = place
                save()
                return .success(place)
            } catch GeocodingError.rateLimited(let delay) {
                rateLimitDelay = delay
                logger.error("Geocoder rate limited; retry in \(Int(delay)) s")
                return .failure(.network)
            } catch {
                logger.error("Geocoding failed: \(String(describing: error), privacy: .public)")
                return .failure(.network)
            }
        }
    }

    /// Display name: `name`, plus `admin1` when present and different (no "Lisbon, Lisbon").
    nonisolated static func place(from result: GeocodingResult) -> ResolvedPlace {
        var display = result.name
        if let admin1 = result.admin1, !admin1.isEmpty, admin1 != result.name { display += ", \(admin1)" }
        return ResolvedPlace(displayName: display, coordinate: result.coordinate, country: result.country)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try encoder.encode(cache).write(to: cacheURL, options: .atomic)
        } catch {
            logger.error("Could not save the geocode cache: \(error.localizedDescription, privacy: .public)")
        }
    }
}
