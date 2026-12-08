import AppKit

/// `mausam-live-wallpaper check` (docs/build.md, Command-line interface): validate the config, resolve
/// the location, print the region, exit. Never creates or changes the config file.
@MainActor
enum CheckCommand {
    static func run() async -> Int32 {
        let url = ConfigStore.configURL(environment: ProcessInfo.processInfo.environment,
                                        home: FileManager.default.homeDirectoryForCurrentUser)
        var config = AppConfiguration()
        if let data = try? Data(contentsOf: url) {
            switch ConfigParser.parse(data) {
            case .success(let parsed):
                config = parsed.configuration
                print("Config:   \(url.path) (ok)")
                for warning in parsed.warnings { print("          warning: \(warning)") }
            case .failure(.unparsable(let line, let message)):
                print("Config:   \(url.path) (error\(line.map { " on line \($0)" } ?? ""): \(message))")
                return ExitCode.invalidConfig
            }
        } else {
            print("Config:   \(url.path) (missing; defaults, created when the wallpaper starts)")
        }

        let source: String
        switch config.location {
        case .none:
            print("Location: not set. Add \"location\" to config.json, for example \"Bengaluru\"")
            return ExitCode.success
        case .name(let name): source = "from \"\(name)\""
        case .coordinate: source = "from coordinates"
        }

        switch await PlaceResolver().resolve(config.location) {
        case .success(let place):
            let country = place.country.map { ", \($0)" } ?? ""
            print(String(format: "Location: %@%@ (%.2f, %.2f) %@", place.displayName, country,
                         place.coordinate.latitude, place.coordinate.longitude, source))
            let frame = NSScreen.screens.first?.frame ?? .zero
            let aspect = frame.height > 0 ? Double(frame.width / frame.height) : 16.0 / 10.0
            // The budget may coarsen the grid; the region is built with the spacing actually used.
            let plan = RequestBudget.plan(width: config.regionWidth, aspect: aspect, spacing: config.gridSpacing,
                                          refreshHours: config.refreshHours, overlay: config.showOverlay)
            let region = RegionMath.makeRegion(around: place.coordinate, width: config.regionWidth,
                                               aspect: aspect, spacing: plan.spacing)
            let grid = RegionMath.makeGrid(for: region)
            print(String(format: "Region:   centre %.1f, %.1f  width %g°  height %g°  grid %d x %d (%d points)",
                         region.center.latitude, region.center.longitude, region.width, region.height,
                         grid.columns, grid.rows, grid.points.count))
            let calls = plan.callsPerDay.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
            let limit = RequestBudget.limit.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
            print("Budget:   \(calls) calls/day (limit \(limit))")
            if plan.refreshHours != config.refreshHours || plan.spacing != config.gridSpacing {
                print(String(format: "          adjusted to stay within it: refresh every %.2g h, grid spacing %g°",
                             plan.refreshHours, plan.spacing))
            }
            return ExitCode.success
        case .failure(.notFound(let name)):
            print("Location: couldn't find \"\(name)\". Check the location in config.json")
            return ExitCode.invalidConfig
        case .failure(.network):
            print("Location: couldn't reach the geocoder; check the network and try again")
            return ExitCode.invalidConfig
        case .failure(.notSet):
            return ExitCode.success
        }
    }
}
