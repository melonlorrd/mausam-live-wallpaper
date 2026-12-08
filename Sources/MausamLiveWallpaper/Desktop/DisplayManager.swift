import AppKit
import Metal
import os

/// Pure comparison of the displays we have windows for against the displays that exist now.
enum DisplayDiff {
    struct Result: Equatable {
        var added: [CGDirectDisplayID]
        var removed: [CGDirectDisplayID]
        var kept: [CGDirectDisplayID]
    }

    /// `current` keeps its order in `added` and `kept`, so the primary display stays first.
    static func compare(existing: Set<CGDirectDisplayID>, current: [CGDirectDisplayID]) -> Result {
        let currentSet = Set(current)
        return Result(
            added: current.filter { !existing.contains($0) },
            removed: existing.subtracting(currentSet).sorted(),
            kept: current.filter { existing.contains($0) }
        )
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }
}

/// Keeps exactly one desktop window per screen, rebuilding on screen changes, and applies the
/// `RenderState` to each window's view. With several displays only the occluded views stop.
@MainActor
final class DisplayManager {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "desktop")
    private let context: RenderContext
    private var controllers: [CGDirectDisplayID: DesktopWindowController] = [:]
    private var observers: [NSObjectProtocol] = []
    private var renderState: RenderState = .paused(.userPaused)
    private var lastReportedAllOccluded = false
    private var spaceObserver: NSObjectProtocol?
    private var coverageTask: Task<Void, Never>?

    /// The window-list fallback runs on Space changes and at this interval, never per frame.
    static let coverageInterval: Duration = .seconds(2)

    /// Called when "every window is occluded" changes.
    var onAllWindowsOccludedChange: ((Bool) -> Void)?
    /// Called after windows were added, removed or resized for a screen change.
    var onScreensChanged: (() -> Void)?

    /// The text overlay, kept on the primary display (the first screen) across screen changes.
    var overlay: OverlayView? { didSet { attachOverlay() } }

    init(context: RenderContext) {
        self.context = context
    }

    func start() {
        reconcile()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        })
        observers.append(center.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.occlusionChanged() }
        })
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkWindowCoverage() }
        }
        coverageTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.coverageInterval)
                self?.checkWindowCoverage()
            }
        }
    }

    func stop() {
        coverageTask?.cancel()
        coverageTask = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        controllers.values.forEach { $0.close() }
        controllers.removeAll()
    }

    func apply(_ state: RenderState) {
        renderState = state
        controllers.values.forEach(applyState)
    }

    /// Quality change: every display reallocates its trail, glow and cloud textures.
    func reallocateTargets() {
        controllers.values.forEach { $0.reallocateTargets() }
    }

    /// Region change: every display starts again from empty trails.
    func clearTrails() {
        controllers.values.forEach { $0.clearTrails() }
    }

    /// The newest trail and glow of a display, for wallpaper stills.
    func latestTargets(for displayID: CGDirectDisplayID) -> (trail: MTLTexture, glow: MTLTexture, cloud: MTLTexture)? {
        controllers[displayID]?.latestTargets
    }

    /// Frames drawn per display since launch, for the `--dev` frame log.
    var frameCounts: [(id: CGDirectDisplayID, frames: Int)] {
        controllers.sorted { $0.key < $1.key }.map { ($0.key, $0.value.frameCount) }
    }

    private func applyState(to controller: DesktopWindowController) {
        if case .running(let framesPerSecond, _) = renderState, !controller.isOccluded {
            controller.setRendering(true, framesPerSecond: framesPerSecond)
        } else {
            controller.setRendering(false, framesPerSecond: 0)
        }
    }

    private func occlusionChanged() {
        for (id, controller) in controllers.sorted(by: { $0.key < $1.key }) {
            controller.refreshOcclusion()
            logger.debug("Display \(id): window occluded = \(controller.isRawOccluded)")
            DevConsole.write("display \(id): window occluded = \(controller.isRawOccluded) (effective \(controller.isOccluded))")
        }
    }

    /// Full-screen apps leave `occlusionState` at visible, so also look for a normal window spanning each display.
    private func checkWindowCoverage() {
        let windows = ScreenCoverage.onScreenWindows(excludingProcess: ProcessInfo.processInfo.processIdentifier)
        for screen in NSScreen.screens {
            guard let id = screen.displayID, let controller = controllers[id] else { continue }
            // Full-screen apps start below the notch and the menu bar's border; every term is read from this
            // screen, so displays with and without a notch work. The visible-frame strip includes the border.
            let menuBarStrip = screen.frame.maxY - screen.visibleFrame.maxY
            let topAllowance = max(screen.safeAreaInsets.top, menuBarStrip, NSStatusBar.system.thickness)
            let covered = ScreenCoverage.isCovered(display: CGDisplayBounds(id), topAllowance: topAllowance, windows: windows)
            guard covered != controller.coveredByWindows else { continue }
            logger.debug("Display \(id): covered by a window = \(covered)")
            DevConsole.write("display \(id): covered by a window = \(covered)")
            controller.setCoveredByWindows(covered)
        }
    }

    /// A window's effective occlusion changed (after the grace period when it became covered).
    private func effectiveOcclusionChanged() {
        controllers.values.forEach(applyState)
        reportOcclusion()
    }

    private func reportOcclusion() {
        let allOccluded = !controllers.isEmpty && controllers.values.allSatisfy(\.isOccluded)
        guard allOccluded != lastReportedAllOccluded else { return }
        lastReportedAllOccluded = allOccluded
        logger.info("All windows occluded = \(allOccluded)")
        DevConsole.write("all windows occluded = \(allOccluded)")
        onAllWindowsOccludedChange?(allOccluded)
    }

    private func reconcile() {
        var screensByID: [CGDirectDisplayID: NSScreen] = [:]
        var order: [CGDirectDisplayID] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            screensByID[id] = screen
            order.append(id)
        }

        let diff = DisplayDiff.compare(existing: Set(controllers.keys), current: order)
        logger.info("Screens changed: \(diff.added.count) added, \(diff.removed.count) removed, \(diff.kept.count) kept")
        DevConsole.write("screens: \(diff.added.count) added, \(diff.removed.count) removed, \(diff.kept.count) kept")

        for id in diff.removed {
            controllers.removeValue(forKey: id)?.close()
        }
        for id in diff.kept {
            if let screen = screensByID[id] { controllers[id]?.updateFrame(to: screen) }
        }
        for id in diff.added {
            if let screen = screensByID[id] {
                let controller = DesktopWindowController(screen: screen, context: context)
                controllers[id] = controller
                controller.onOcclusionChange = { [weak self] in self?.effectiveOcclusionChanged() }
                applyState(to: controller)
            }
        }
        attachOverlay()
        reportOcclusion()
        onScreensChanged?()
    }

    private func attachOverlay() {
        guard let overlay, let primary = NSScreen.screens.first?.displayID, let controller = controllers[primary] else { return }
        controller.attachOverlay(overlay)
    }
}
