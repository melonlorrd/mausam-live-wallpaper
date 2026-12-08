import AppKit
import Metal
import os

/// Owns the app's components. Grows with later tasks.
@MainActor
final class AppCoordinator {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "app")
    private let dev: Bool
    private let resourcesOverride: String?
    private var menuBar: MenuBarController?
    private var displayManager: DisplayManager?
    private var shaderLibrary: ShaderLibrary?
    private var wallpaperMirror: WallpaperMirror?
    private var fieldSource: SyntheticFieldSource?
    private var windDebug: WindDebugPass?
    private var debugPanel: DebugPanelController?
    private var debugStatsTask: Task<Void, Never>?
    private var renderContext: RenderContext?
    private var isQuitting = false
    private let visibility = VisibilityMonitor()
    private var userPaused = false
    private var frameLogTask: Task<Void, Never>?

    init(arguments: ParsedArguments) {
        dev = arguments.dev
        resourcesOverride = arguments.resourcesPath
    }

    func start() {
        menuBar = MenuBarController(
            onTogglePause: { [weak self] in self?.toggleUserPause() },
            onQuit: { [weak self] in self?.quit() },
            onShowDebugPanel: dev ? { [weak self] in self?.showDebugPanel() } : nil
        )

        guard let resources = ResourceLocator.locate(override: resourcesOverride, executableURL: Bundle.main.executableURL)
        else {
            logger.error("Resources folder not found")
            FileHandle.standardError.write(Data("\(AppInfo.executableName): Resources folder not found\n".utf8))
            exit(ExitCode.missingResources)
        }
        logger.info("Resources at \(resources.path, privacy: .public)")
        DevConsole.write("resources at \(resources.path)")

        if let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() {
            let field = SyntheticFieldSource(textures: FieldTextures(device: device), grid: Self.currentGrid())
            fieldSource = field
            field.start()
            if dev { windDebug = WindDebugPass(device: device, pixelFormat: DesktopWindowController.pixelFormat, field: field) }
            // Config default quality until ConfigStore (task 3.3); power adaptation is task 6.1.
            let particles = ParticleSystem(device: device, queue: queue, field: field, quality: .balanced)
            let context = RenderContext(device: device, queue: queue, field: field,
                                        trails: TrailPass(device: device),
                                        composite: CompositePass(device: device, drawableFormat: DesktopWindowController.pixelFormat),
                                        windDebug: windDebug, particles: particles)
            renderContext = context
            loadShaders(device: device, directory: resources.appendingPathComponent("Shaders", isDirectory: true))
            let manager = DisplayManager(context: context)
            context.latestTargets = { [weak manager] in manager?.latestTargets(for: $0) }
            manager.onAllWindowsOccludedChange = { [visibility] in visibility.setAllWindowsOccluded($0) }
            let mirror = WallpaperMirror(context: context)
            wallpaperMirror = mirror
            manager.onScreensChanged = { [weak self] in
                self?.fieldSource?.setGrid(Self.currentGrid())
                self?.mirrorWallpaper(reason: "displays changed")
            }
            visibility.onChange = { [weak self, weak manager] state in
                manager?.apply(state)
                if !state.isRunning { self?.mirrorWallpaper(reason: "paused") }
            }
            mirror.startTimer { [visibility] in visibility.state.isRunning }
            manager.start()
            manager.apply(visibility.state)
            displayManager = manager
        } else {
            logger.error("No Metal device or command queue available; no wallpaper windows created")
        }
        visibility.start()
        if dev { startFrameLog() }
        logger.info("Started \(AppInfo.name, privacy: .public) \(AppInfo.version, privacy: .public)")
    }

    /// Windows show the background colour until this finishes (docs/overview.md, Startup sequence).
    private func loadShaders(device: MTLDevice, directory: URL) {
        let library = ShaderLibrary(device: device, shadersDirectory: directory)
        shaderLibrary = library
        library.onReload = { [weak self] in self?.rebuildPipelines() }
        Task {
            do {
                try await library.loadAll()
                try windDebug?.rebuild(from: library)
                try renderContext?.particles?.rebuild(from: library)
                try renderContext?.trails.rebuild(from: library)
                try renderContext?.composite.rebuild(from: library)
                // After the 3 s fade-in, once trails have built up, so the first still shows the scene.
                Task {
                    try? await Task.sleep(for: .seconds(5))
                    mirrorWallpaper(reason: "launch")
                }
            } catch {
                logger.error("Shader compilation failed: \(String(describing: error), privacy: .public)")
                FileHandle.standardError.write(Data("\(AppInfo.executableName): shader error: \(error)\n".utf8))
                if !dev { exit(ExitCode.shaderCompileError) }
            }
            if dev { library.startWatching() }
        }
    }

    private func rebuildPipelines() {
        guard let library = shaderLibrary else { return }
        do {
            try windDebug?.rebuild(from: library)
            try renderContext?.particles?.rebuild(from: library)
            try renderContext?.trails.rebuild(from: library)
            try renderContext?.composite.rebuild(from: library)
        } catch {
            logger.error("Pipeline rebuild failed, keeping previous: \(String(describing: error), privacy: .public)")
            DevConsole.write("pipeline rebuild failed, keeping previous: \(error)")
        }
    }

    /// D31: keeps the system wallpaper in step with the live view (docs/desktop-integration.md).
    private func mirrorWallpaper(reason: String) {
        guard let mirror = wallpaperMirror else { return }
        Task { await mirror.mirror(reason: reason) }
    }

    /// Region grid before Milestone 3: config defaults (regionWidth 24, gridSpacing 1, docs/app-and-settings.md)
    /// and the primary display's aspect (D12), read at runtime.
    private static func currentGrid() -> SyntheticField.Grid {
        let frame = NSScreen.screens.first?.frame ?? .zero
        let aspect = frame.height > 0 ? Double(frame.width / frame.height) : 16.0 / 10.0
        return SyntheticField.Grid(width: 24, spacing: 1, aspect: aspect)
    }

    /// `--dev` Debug Panel (task 2.6). Settings apply immediately; read-outs update once a second while open.
    private func showDebugPanel() {
        if debugPanel == nil {
            let panel = DebugPanelController()
            panel.settings.onChange = { [weak self] in self?.applyDebugSettings() }
            panel.onOpen = { [weak self] in self?.startDebugStats() }
            panel.onClose = { [weak self] in self?.stopDebugStats() }
            debugPanel = panel
        }
        debugPanel?.show()
    }

    private func applyDebugSettings() {
        guard let settings = debugPanel?.settings else { return }
        fieldSource?.setMood(settings.mood)
        fieldSource?.sunElevation = settings.overrideSun ? Float(settings.sunElevation) : SyntheticFieldSource.nightElevation
        renderContext?.particles?.isFrozen = settings.freeze
        windDebug?.isEnabled = settings.showWindField
        DevConsole.write("debug: mood \(settings.mood.rawValue), sun \(settings.overrideSun ? "\(Int(settings.sunElevation))" : "night"), "
            + "freeze \(settings.freeze), wind field \(settings.showWindField)")
    }

    private func startDebugStats() {
        guard debugStatsTask == nil else { return }
        let timer = GPUTimer()
        renderContext?.gpuTimer = timer
        debugStatsTask = Task { [weak self] in
            var previous = self?.displayManager?.frameCounts.reduce(0) { $0 + $1.frames } ?? 0
            var previousTime = AppClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let settings = self.debugPanel?.settings else { return }
                let frames = self.displayManager?.frameCounts.reduce(0) { $0 + $1.frames } ?? 0
                let now = AppClock.now
                // Average per display, so several displays do not add up to more than the frame rate.
                let displays = max(self.displayManager?.frameCounts.count ?? 1, 1)
                settings.framesPerSecond = Double(frames - previous) / Double(displays) / (now - previousTime)
                settings.gpuMilliseconds = timer.takeAverageMilliseconds()
                (previous, previousTime) = (frames, now)
            }
        }
    }

    private func stopDebugStats() {
        debugStatsTask?.cancel()
        debugStatsTask = nil
        renderContext?.gpuTimer = nil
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
                let gpuMB = (self.renderContext?.device.currentAllocatedSize ?? 0) / 1_000_000
                DevConsole.write("frames in last 2 s: \(summary); Metal allocated \(gpuMB) MB")
                previous = Dictionary(uniqueKeysWithValues: counts.map { ($0.id, $0.frames) })
            }
        }
    }

    /// Leaves a final still as the system wallpaper (D31), then exits.
    private func quit() {
        guard !isQuitting else { return }
        isQuitting = true
        logger.info("Quit requested")
        frameLogTask?.cancel()
        shaderLibrary?.stopWatching()
        visibility.stop()
        wallpaperMirror?.stop()
        fieldSource?.stop()
        Task {
            await wallpaperMirror?.mirror(reason: "quit")
            displayManager?.stop()
            exit(ExitCode.success)
        }
    }
}
