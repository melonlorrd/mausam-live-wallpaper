import AppKit
import IOKit.ps
import os

/// Watches sleep, display sleep, screen lock, power source, Low Power Mode and thermal state, combines them
/// with the user pause, the config and the occlusion reported by `DisplayManager`, and reports the
/// resulting `RenderState`.
@MainActor
final class VisibilityMonitor {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "visibility")
    private var model = VisibilityModel()
    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var powerSource: CFRunLoopSource?
    private(set) var state: RenderState
    var onChange: ((RenderState) -> Void)?

    init() {
        // Power inputs are read at once so the first quality is already the adapted one.
        model.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        model.thermalState = ProcessInfo.processInfo.thermalState
        model.onBattery = Self.isOnBattery()
        state = model.renderState()
    }

    /// The quality to allocate at launch: the adapted quality, whether or not rendering is paused.
    var startingQuality: QualityLevel {
        if case .running(_, let quality) = model.running { return quality }
        return .low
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

        let processInfo = ProcessInfo.processInfo
        observe(NotificationCenter.default, .NSProcessInfoPowerStateDidChange) {
            $0.lowPowerMode = processInfo.isLowPowerModeEnabled
        }
        observe(NotificationCenter.default, ProcessInfo.thermalStateDidChangeNotification) {
            $0.thermalState = processInfo.thermalState
        }
        // IOKit calls back on the main run loop; the callback cannot capture, so it posts a notification.
        observe(NotificationCenter.default, Self.powerSourceChanged) { $0.onBattery = Self.isOnBattery() }
        if let source = IOPSNotificationCreateRunLoopSource({ _ in
            NotificationCenter.default.post(name: VisibilityMonitor.powerSourceChanged, object: nil)
        }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSource = source
        }
        update {
            $0.lowPowerMode = processInfo.isLowPowerModeEnabled
            $0.thermalState = processInfo.thermalState
            $0.onBattery = Self.isOnBattery()
        }
    }

    func stop() {
        tokens.forEach { $0.center.removeObserver($0.token) }
        tokens.removeAll()
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
        powerSource = nil
    }

    func setUserPaused(_ paused: Bool) { update { $0.userPaused = paused } }

    func setAllWindowsOccluded(_ occluded: Bool) { update { $0.allWindowsOccluded = occluded } }

    func setConfig(quality: QualityLevel, batterySaver: Bool) {
        update {
            $0.configuredQuality = quality
            $0.batterySaver = batterySaver
        }
    }

    nonisolated static let powerSourceChanged = Notification.Name("com.example.mausam-live-wallpaper.powerSourceChanged")

    /// True unless the providing power source is AC (a desktop Mac without a battery reports AC).
    nonisolated static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) != kIOPSACPowerValue
    }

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
