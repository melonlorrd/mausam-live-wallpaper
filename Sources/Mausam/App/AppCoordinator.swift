import AppKit
import Metal
import os

/// Owns the app's components. Grows with later tasks.
@MainActor
final class AppCoordinator {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "app")
    private let dev: Bool
    private var menuBar: MenuBarController?
    private var displayManager: DisplayManager?
    private let visibility = VisibilityMonitor()
    private var userPaused = false
    private var frameLogTask: Task<Void, Never>?

    init(dev: Bool) {
        self.dev = dev
    }

    func start() {
        menuBar = MenuBarController(
            onTogglePause: { [weak self] in self?.toggleUserPause() },
            onQuit: { [weak self] in self?.quit() }
        )

        if let device = MTLCreateSystemDefaultDevice() {
            let manager = DisplayManager(device: device)
            manager.onAllWindowsOccludedChange = { [visibility] in visibility.setAllWindowsOccluded($0) }
            visibility.onChange = { [weak manager] in manager?.apply($0) }
            manager.start()
            manager.apply(visibility.state)
            displayManager = manager
        } else {
            logger.error("No Metal device available; no wallpaper windows created")
        }
        visibility.start()
        if dev { startFrameLog() }
        logger.info("Started \(AppInfo.name, privacy: .public) \(AppInfo.version, privacy: .public)")
    }

    private func toggleUserPause() {
        userPaused.toggle()
        menuBar?.setUserPaused(userPaused)
        visibility.setUserPaused(userPaused)
    }

    /// With `--dev`, logs frames drawn per display every 2 s so pausing can be verified.
    private func startFrameLog() {
        frameLogTask = Task { [weak self] in
            var previous: [CGDirectDisplayID: Int] = [:]
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, let manager = self.displayManager else { return }
                let counts = manager.frameCounts
                let summary = counts.map { "display \($0.id): \($0.frames - (previous[$0.id] ?? 0))" }
                    .joined(separator: ", ")
                self.logger.info("Frames in last 2 s: \(summary, privacy: .public)")
                DevConsole.write("frames in last 2 s: \(summary)")
                previous = Dictionary(uniqueKeysWithValues: counts.map { ($0.id, $0.frames) })
            }
        }
    }

    private func quit() {
        logger.info("Quit requested")
        frameLogTask?.cancel()
        visibility.stop()
        displayManager?.stop()
        exit(ExitCode.success)
    }
}
