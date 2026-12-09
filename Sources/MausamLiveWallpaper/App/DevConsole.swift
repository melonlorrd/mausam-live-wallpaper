import Foundation

/// With `--dev`, mirrors key diagnostics to stderr so they are visible in the terminal that ran
/// `scripts/run-dev.sh`, without `log stream` (which needs an admin account on some Macs).
/// Not used for regular logging, which stays on `os.Logger`.
@MainActor
enum DevConsole {
    static var isEnabled = false
    private static let startTime = ProcessInfo.processInfo.systemUptime

    static func write(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let elapsed = String(format: "%.2f", ProcessInfo.processInfo.systemUptime - startTime)
        FileHandle.standardError.write(Data("[mausam-live-wallpaper +\(elapsed)s] \(message())\n".utf8))
    }
}
