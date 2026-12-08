import AppKit
import Foundation

switch ArgumentParser.parse(Array(CommandLine.arguments.dropFirst())) {
case .failure(let error):
    let message: String
    switch error {
    case .unknownArgument(let argument): message = "unknown argument: \(argument)"
    case .missingValue(let option): message = "missing value for \(option)"
    }
    FileHandle.standardError.write(Data("\(AppInfo.executableName): \(message)\n\n\(ArgumentParser.usage)\n".utf8))
    exit(ExitCode.badUsage)

case .success(let arguments):
    switch arguments.command {
    case .help:
        print(ArgumentParser.usage)
        exit(ExitCode.success)
    case .version:
        print("\(AppInfo.executableName) \(AppInfo.version)")
        exit(ExitCode.success)
    case .check:
        exit(await CheckCommand.run())
    case .restoreWallpaper:
        exit(WallpaperMirror.restore())
    case .run:
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        DevConsole.isEnabled = arguments.dev
        let coordinator = AppCoordinator(arguments: arguments)
        coordinator.start()
        application.run()
    }
}
