/// Process exit codes, see docs/build.md (Command-line interface).
enum ExitCode {
    static let success: Int32 = 0
    static let invalidConfig: Int32 = 1
    /// `restore-wallpaper` could not set a recorded wallpaper.
    static let restoreFailed: Int32 = 1
    static let missingResources: Int32 = 2
    static let shaderCompileError: Int32 = 3
    static let badUsage: Int32 = 64
}

enum AppInfo {
    static let name = "Mausam Live Wallpaper"
    static let executableName = "mausam-live-wallpaper"
    static let version = "0.1.0"
    static let loggerSubsystem = "com.example.mausam-live-wallpaper"
}

/// What the command line asks the program to do.
enum Command: Equatable {
    case run
    case check
    case restoreWallpaper
    case version
    case help
}

struct ParsedArguments: Equatable {
    var command: Command = .run
    var dev = false
    var resourcesPath: String?
}

enum ArgumentError: Error, Equatable {
    case unknownArgument(String)
    case missingValue(String)
}

/// Pure argument parsing so it can be unit-tested. `arguments` excludes the program name.
enum ArgumentParser {
    static func parse(_ arguments: [String]) -> Result<ParsedArguments, ArgumentError> {
        var parsed = ParsedArguments()
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--help", "-h":
                parsed.command = .help
            case "--version":
                parsed.command = .version
            case "check":
                parsed.command = .check
            case "restore-wallpaper":
                parsed.command = .restoreWallpaper
            case "--dev":
                parsed.dev = true
            case "--resources":
                index += 1
                guard index < arguments.count else { return .failure(.missingValue(argument)) }
                parsed.resourcesPath = arguments[index]
            default:
                return .failure(.unknownArgument(argument))
            }
            index += 1
        }
        return .success(parsed)
    }

    static let usage = """
    Usage: \(AppInfo.executableName) [command] [options]

    Commands:
      (none)        Run the wallpaper
      check         Validate the config, resolve the location, print the region and exit
      restore-wallpaper  Put back the system wallpaper used before the app mirrored itself, and exit

    Options:
      --dev                Run with shader hot reload and the Debug Panel menu item
      --resources <path>   Use this Resources folder
      --version            Print the version and exit
      --help               Print this help and exit
    """
}
