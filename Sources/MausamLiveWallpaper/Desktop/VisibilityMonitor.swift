import AppKit
import os

/// Watches sleep, display sleep and screen lock, combines them with the user pause and the
/// occlusion reported by `DisplayManager`, and reports the resulting `RenderState`.
@MainActor
final class VisibilityMonitor {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "visibility")
    private var model = VisibilityModel()
    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private(set) var state: RenderState
    var onChange: ((RenderState) -> Void)?

    init() {
        state = model.renderState()
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.displayAsleep = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.displayAsleep = false }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.systemSleep = true }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.systemSleep = false }

        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
    }

    func stop() {
        tokens.forEach { $0.center.removeObserver($0.token) }
        tokens.removeAll()
    }

    func setUserPaused(_ paused: Bool) { update { $0.userPaused = paused } }

    func setAllWindowsOccluded(_ occluded: Bool) { update { $0.allWindowsOccluded = occluded } }

    private func observe(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        change: @escaping @MainActor (inout VisibilityModel) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(change) }
        }
        tokens.append((center, token))
    }

    private func update(_ change: (inout VisibilityModel) -> Void) {
        change(&model)
        let newState = model.renderState()
        guard newState != state else { return }
        state = newState
        logger.info("Render state: \(String(describing: newState), privacy: .public)")
        DevConsole.write("render state: \(newState)")
        onChange?(newState)
    }
}
