import AppKit
import Metal
import Network
import os

/// Owns the app's components and wires them together.
@MainActor
final class AppCoordinator {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "app")
    private let dev: Bool
    private let resourcesOverride: String?
    private var menuBar: MenuBarController?
    private var displayManager: DisplayManager?
    private var shaderLibrary: ShaderLibrary?
    private var wallpaperMirror: WallpaperMirror?
    private var fieldSource: FieldSource?
    private var windDebug: WindDebugPass?
    private var debugPanel: DebugPanelController?
    private var debugStatsTask: Task<Void, Never>?
    private var renderContext: RenderContext?
    private var configStore: ConfigStore?
    private let placeResolver = PlaceResolver()
    /// Real forecasts. Wrapped so the Debug Panel can simulate a lost network.
    private let weatherProvider = SwitchableProvider(OpenMeteoProvider())
    private lazy var weather = WeatherScheduler(provider: weatherProvider, cache: WeatherCache())
    private var latestField: FieldForecast?
    private var latestPoint: PointForecast?
    private let overlay = OverlayView(frame: .zero)
    private lazy var about = AboutWindowController { [weak self] in
        (self?.configStore?.url ?? Self.configURL()).path
    }
    private let networkMonitor = NWPathMonitor()
    /// nil until the first report.
    private var networkWasSatisfied: Bool?
    private var systemObservers: [NSObjectProtocol] = []
    /// The last place resolved in this session; kept when a later lookup fails or the location is removed.
    private var place: ResolvedPlace?
    /// Debug Panel test location; takes precedence over `place` while set.
    private var debugPlace: ResolvedPlace?
    private var effectivePlace: ResolvedPlace? { debugPlace ?? place }
    private var region: Region?
    /// The region being faded to during a transition.
    private var targetRegion: Region?
    private var transitionTask: Task<Void, Never>?
    /// "Finding Lisbon…" or a not-found message; shown unless the config itself has an error.
    private var locationStatus: String?
    private var resolveTask: Task<Void, Never>?
    private var resolveFailures = 0
    private var isQuitting = false
    private let visibility = VisibilityMonitor()
    private var userPaused = false
    private var frameLogTask: Task<Void, Never>?

    init(arguments: ParsedArguments) {
        dev = arguments.dev
        resourcesOverride = arguments.resourcesPath
    }

    func start() {
        menuBar = MenuBarController(actions: .init(
            togglePause: { [weak self] in self?.toggleUserPause() },
            openConfig: { [weak self] in self?.openConfig() },
            revealConfig: { [weak self] in self?.revealConfig() },
            reloadConfig: { [weak self] in self?.configStore?.reload() },
            showAbout: { [weak self] in self?.about.show() },
            showDebugPanel: dev ? { [weak self] in self?.showDebugPanel() } : nil,
            quit: { [weak self] in self?.quit() }
        ))

        guard let resources = ResourceLocator.locate(override: resourcesOverride, executableURL: Bundle.main.executableURL)
        else {
            logger.error("Resources folder not found")
            FileHandle.standardError.write(Data("\(AppInfo.executableName): Resources folder not found\n".utf8))
            exit(ExitCode.missingResources)
        }
        logger.info("Resources at \(resources.path, privacy: .public)")
        DevConsole.write("resources at \(resources.path)")

        let store = ConfigStore(url: Self.configURL(), defaultFile: resources.appendingPathComponent("default-config.json"))
        store.start()
        store.onChange = { [weak self] new, old in self?.applyConfig(new, previous: old) }
        store.onStatusChange = { [weak self] in self?.updateStatusLine() }
        configStore = store
        logger.info("Config at \(store.url.path, privacy: .public)")
        DevConsole.write("config at \(store.url.path)")

        startRendering(resources: resources, config: store.current)
        startWeatherObservers()
        resolveLocation()
        startSunTimer()
        updateStatusLine()
        visibility.start()
        if dev { startFrameLog() }
        logger.info("Started \(AppInfo.name, privacy: .public) \(AppInfo.version, privacy: .public)")
    }

    private static func configURL() -> URL {
        ConfigStore.configURL(environment: ProcessInfo.processInfo.environment,
                              home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Creates the Metal context, the desktop windows and the wallpaper mirror. Without a Metal device the app
    /// still runs (menu, config, weather) but draws nothing.
    private func startRendering(resources: URL, config: AppConfiguration) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let statics = StaticTextures(device: device, resources: resources) else {
            logger.error("No Metal device or command queue available; no wallpaper windows created")
            return
        }
        let field = FieldSource(textures: FieldTextures(device: device), grid: currentGrid())
        fieldSource = field
        field.coastlines = OpacityFade(visible: config.showCoastlines)
        field.clouds = OpacityFade(visible: config.showClouds)
        field.start()
        if dev { windDebug = WindDebugPass(device: device, pixelFormat: DesktopWindowController.pixelFormat, field: field) }
        // Start at the adapted quality (power state already known), so launch never switches at once.
        visibility.setConfig(quality: config.quality, batterySaver: config.batterySaver)
        let quality = visibility.startingQuality
        let particles = ParticleSystem(device: device, queue: queue, field: field, quality: quality)
        let context = RenderContext(device: device, queue: queue, field: field, quality: quality,
                                    trails: TrailPass(device: device),
                                    composite: CompositePass(device: device, drawableFormat: DesktopWindowController.pixelFormat),
                                    clouds: CloudPass(device: device), statics: statics,
                                    windDebug: windDebug, particles: particles)
        renderContext = context
        loadShaders(device: device, directory: resources.appendingPathComponent("Shaders", isDirectory: true))
        let manager = DisplayManager(context: context)
        context.latestTargets = { [weak manager] in manager?.latestTargets(for: $0) }
        manager.onAllWindowsOccludedChange = { [visibility] in visibility.setAllWindowsOccluded($0) }
        let mirror = WallpaperMirror(context: context)
        mirror.isEnabled = config.mirrorSystemWallpaper
        wallpaperMirror = mirror
        manager.onScreensChanged = { [weak self] in
            guard let self else { return }
            self.fieldSource?.setGrid(self.currentGrid())
            self.updateRegion()
            self.mirrorWallpaper(reason: "displays changed")
        }
        visibility.onChange = { [weak self, weak manager] state in
            manager?.apply(state)
            if case .running(_, let quality) = state { self?.applyQuality(quality) }
            if !state.isRunning { self?.mirrorWallpaper(reason: "paused") }
        }
        mirror.startTimer { [visibility] in visibility.state.isRunning }
        mirror.startSpaceRefresh()
        manager.start()
        manager.apply(visibility.state)
        manager.overlay = overlay
        displayManager = manager
    }

    /// Windows show the background colour until this finishes (docs/overview.md, Startup sequence).
    private func loadShaders(device: MTLDevice, directory: URL) {
        let library = ShaderLibrary(device: device, shadersDirectory: directory)
        shaderLibrary = library
        library.onReload = { [weak self] in self?.rebuildPipelines() }
        Task {
            do {
                try await library.loadAll()
                try buildPipelines(from: library)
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

    private func buildPipelines(from library: ShaderLibrary) throws {
        try windDebug?.rebuild(from: library)
        try renderContext?.particles?.rebuild(from: library)
        try renderContext?.trails.rebuild(from: library)
        try renderContext?.composite.rebuild(from: library)
        try renderContext?.clouds.rebuild(from: library)
    }

    private func rebuildPipelines() {
        guard let library = shaderLibrary else { return }
        do {
            try buildPipelines(from: library)
        } catch {
            logger.error("Pipeline rebuild failed, keeping previous: \(String(describing: error), privacy: .public)")
            DevConsole.write("pipeline rebuild failed, keeping previous: \(error)")
        }
    }

    /// Keeps the system wallpaper in step with the live view (docs/desktop-integration.md).
    private func mirrorWallpaper(reason: String) {
        guard let mirror = wallpaperMirror else { return }
        Task { await mirror.mirror(reason: reason) }
    }

    /// The primary display's aspect, which shapes the region.
    private func primaryAspect() -> Double {
        let frame = NSScreen.screens.first?.frame ?? .zero
        // Only reached with no screens, when nothing is drawn anyway.
        return frame.height > 0 ? Double(frame.width / frame.height) : 16.0 / 10.0
    }

    /// The request budget may lengthen the refresh interval and coarsen the grid (docs/weather-data.md).
    private func budgetPlan() -> RequestBudget.Plan {
        let config = configStore?.current ?? AppConfiguration()
        return RequestBudget.plan(width: config.regionWidth, aspect: primaryAspect(), spacing: config.gridSpacing,
                                  refreshHours: config.refreshHours, overlay: config.showOverlay)
    }

    /// Region size from the config width, the budget's spacing and the primary display's aspect.
    private func currentGrid() -> GridLayout {
        let config = configStore?.current ?? AppConfiguration()
        return GridLayout(width: config.regionWidth, spacing: budgetPlan().spacing, aspect: primaryAspect())
    }

    // MARK: Config

    /// Applies only what changed (docs/app-and-settings.md, Lifecycle).
    private func applyConfig(_ config: AppConfiguration, previous: AppConfiguration) {
        if config.regionWidth != previous.regionWidth || config.gridSpacing != previous.gridSpacing
            || config.refreshHours != previous.refreshHours || config.showOverlay != previous.showOverlay {
            fieldSource?.setGrid(currentGrid())
            updateRegion()
            startWeather()
        }
        if config.location != previous.location {
            resolveFailures = 0
            resolveLocation()
        }
        if config.showCoastlines != previous.showCoastlines {
            fieldSource?.coastlines.set(visible: config.showCoastlines, at: AppClock.now)
        }
        if config.showClouds != previous.showClouds {
            fieldSource?.clouds.set(visible: config.showClouds, at: AppClock.now)
        }
        if config.mirrorSystemWallpaper != previous.mirrorSystemWallpaper {
            wallpaperMirror?.isEnabled = config.mirrorSystemWallpaper
            if config.mirrorSystemWallpaper { mirrorWallpaper(reason: "enabled in config") }
        }
        if config.quality != previous.quality || config.batterySaver != previous.batterySaver {
            visibility.setConfig(quality: config.quality, batterySaver: config.batterySaver)
        }
        updateStatusLine()
    }

    private func updateStatusLine() {
        guard let store = configStore else { return }
        if let error = store.lastError {
            menuBar?.setStatus(error)
        } else if let locationStatus {
            menuBar?.setStatus(locationStatus)
        } else if let place = effectivePlace {
            menuBar?.setStatus(WeatherStatusText.line(place: place.displayName, status: weather.status, now: Date()))
        } else {
            menuBar?.setStatus("Set a location in config.json")
        }
        updateOverlay()
    }

    /// Shown only with `showOverlay` and a place; the text refreshes with the status line
    /// (docs/visual-design.md, Overlay).
    private func updateOverlay() {
        guard let place = effectivePlace else {
            overlay.setVisible(false)
            return
        }
        // A point forecast from before a location change belongs to another place.
        let snapped = RegionMath.snap(place.coordinate, spacing: budgetPlan().spacing)
        let point = latestPoint?.coordinate == snapped ? latestPoint : nil
        overlay.show(OverlayText.lines(place: place.displayName, point: point, status: weather.status, now: Date()))
        overlay.setVisible(configStore?.current.showOverlay ?? false)
    }

    // MARK: Location

    /// Resolves the config `location` in the background (docs/location-and-regions.md, Where the location comes from).
    private func resolveLocation() {
        resolveTask?.cancel()
        guard let store = configStore else { return }
        let setting = store.current.location
        if case .name(let name) = setting, placeResolver.cached(name) == nil {
            locationStatus = "Finding \(name)…"
            updateStatusLine()
        }
        resolveTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.placeResolver.resolve(setting)
            guard !Task.isCancelled else { return }
            self.handleResolution(result, for: setting)
        }
    }

    private func handleResolution(_ result: Result<ResolvedPlace, PlaceError>, for setting: LocationSetting) {
        switch result {
        case .success(let resolved):
            place = resolved
            locationStatus = nil
            resolveFailures = 0
            logger.info("Location resolved")
            DevConsole.write("location: \(resolved.displayName) (\(resolved.coordinate.latitude), \(resolved.coordinate.longitude))")
            updateRegion()
        case .failure(.notSet):
            // Keep a place from earlier in this session; otherwise the synthetic sky without a region.
            locationStatus = nil
        case .failure(.notFound(let name)):
            locationStatus = "Couldn't find \"\(name)\". Check the location in config.json"
        case .failure(.network):
            let normal = (configStore?.current.refreshHours ?? 2) * 3600
            let delay = placeResolver.rateLimitDelay ?? RetrySchedule.delay(afterFailure: resolveFailures, normalInterval: normal)
            resolveFailures += 1
            DevConsole.write("geocoding failed; retry in \(Int(delay)) s")
            resolveTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.resolveLocation()
            }
        }
        updateStatusLine()
    }

    // MARK: Weather

    /// (Re)starts the fetch loop for the region being shown or, during a change, the one being moved to; the
    /// scheduler only restarts when something changed.
    private func startWeather() {
        guard let region = targetRegion ?? region, let config = configStore?.current else { return }
        let plan = budgetPlan()
        let point = config.showOverlay ? effectivePlace.map { RegionMath.snap($0.coordinate, spacing: plan.spacing) } : nil
        weather.start(.init(region: region, refreshInterval: plan.refreshHours * 3600, pointCoordinate: point))
    }

    private func startWeatherObservers() {
        // `--dev` only: start offline (MAUSAM_SIMULATE_OFFLINE=1) to test an offline cold start without
        // turning the network off.
        if dev, ProcessInfo.processInfo.environment["MAUSAM_SIMULATE_OFFLINE"] == "1" {
            weatherProvider.offline = true
            DevConsole.write("weather: simulating offline from launch")
        }
        weather.onField = { [weak self] field in self?.receive(field) }
        weather.onPoint = { [weak self] point in
            self?.latestPoint = point
            self?.updateOverlay()
        }
        weather.onStatusChange = { [weak self] in self?.updateStatusLine() }
        let center = NSWorkspace.shared.notificationCenter
        // Sleep cancels any fetch in flight; wake fetches if the data is overdue.
        systemObservers.append(center.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.weather.stop() }
        })
        systemObservers.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.startWeather() }
        })
        // The monitor reports the current state as soon as it starts; only a change from unavailable to
        // available means the network was restored.
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                defer { self.networkWasSatisfied = satisfied }
                if satisfied, self.networkWasSatisfied == false { self.weather.fetchIfOverdue() }
            }
        }
        networkMonitor.start(queue: DispatchQueue(label: "\(AppInfo.loggerSubsystem).network"))
    }

    /// A forecast from the cache or a fetch (docs/location-and-regions.md, Region change sequence).
    private func receive(_ field: FieldForecast) {
        latestField = field
        updateStatusLine()
        let fieldRegion = field.grid.region
        if let targetRegion, fieldRegion == targetRegion {
            // Data for the region being moved to is ready: now fade over to it.
            transition(to: targetRegion, field: field)
        } else if fieldRegion == region {
            if fieldSource?.forecast == nil, fieldSource?.moodOverride == false {
                // First real data replacing the synthetic sky: a visible change, so it fades (rule 12).
                transition(to: fieldRegion, field: field)
            } else {
                // A routine refresh of the region on screen.
                fieldSource?.setForecast(field)
            }
        }
    }

    // MARK: Sun

    private var sunTask: Task<Void, Never>?

    /// The sun moves about 0.25° a minute; updating once a minute is smooth enough and keeps the work out
    /// of the render loop.
    private func startSunTimer() {
        updateSun()
        sunTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.updateSun()
                self?.updateStatusLine()  // "updated 40 min ago" keeps counting
            }
        }
    }

    /// Sun at the region centre now (or at the Debug Panel's time of day); Night without a region.
    private func updateSun() {
        guard let field = fieldSource else { return }
        let settings = debugPanel?.settings
        let center = region?.center
        guard center != nil || settings?.overrideTime == true else {
            field.sunElevation = FieldSource.nightElevation
            return
        }
        let location = center ?? Coordinate(latitude: 0, longitude: 0)
        let date = settings?.overrideTime == true
            ? DebugSettings.date(solarHour: settings?.solarHour ?? 12, longitude: location.longitude, day: Date())
            : Date()
        let sun = SolarPosition.angles(at: date, coordinate: location)
        field.sunElevation = Float(sun.elevation)
        field.sunAzimuth = Float(sun.azimuth)
    }

    /// A new region only when the place leaves the hysteresis zone or the size, spacing or aspect changed.
    private func updateRegion() {
        guard let place = effectivePlace, let config = configStore?.current else { return }
        let grid = currentGrid()
        let candidate = RegionMath.makeRegion(around: place.coordinate, width: config.regionWidth,
                                              aspect: grid.width / grid.height, spacing: grid.spacing)
        // Compare with the region being faded to, so changes during a transition do not pile up.
        if let current = targetRegion ?? region, current.width == candidate.width, current.height == candidate.height,
           current.spacing == candidate.spacing, !RegionMath.needsNewRegion(current: current, location: place.coordinate) {
            return
        }
        if region == nil {
            // The first region of a session is shown at once (synthetic sky); its data loads or fetches next.
            applyRegion(candidate)
        } else {
            // Fetch (or load) the new region's data first; the fade starts when it arrives. Without data the
            // old region stays on screen while the scheduler retries.
            targetRegion = candidate
            startWeather()
            DevConsole.write("region change: waiting for data")
        }
    }

    private func applyRegion(_ candidate: Region) {
        region = candidate
        targetRegion = nil
        startWeather()
        fieldSource?.regionCenter = SIMD2(Float(candidate.center.latitude), Float(candidate.center.longitude))
        updateSun()
        logger.info("New region")
        DevConsole.write(String(format: "region: centre %.1f, %.1f  width %g  height %g",
                                candidate.center.latitude, candidate.center.longitude, candidate.width, candidate.height))
    }

    private var qualityTask: Task<Void, Never>?

    /// Starts fading the scene out from wherever the fade is now, so a change mid-transition never jumps.
    /// Returns the fade-out duration: the full `regionChangeSeconds` from fully visible, less from partway.
    private func beginFadeOut(_ particles: ParticleSystem) -> TimeInterval {
        let now = AppClock.now
        let duration = SceneFade.regionChangeSeconds * Double(particles.fade.value(at: now))
        particles.fade = particles.fade.retargeted(to: 0, at: now, duration: duration)
        return duration
    }

    private func beginFadeIn(_ particles: ParticleSystem) {
        particles.fade = SceneFade(from: 0, to: 1, start: AppClock.now, duration: SceneFade.regionChangeSeconds)
    }

    /// A quality change reallocates per-display textures and re-seeds the particles (docs/performance.md).
    /// Fades out and back in like a region change, so the switch is never a jump.
    private func applyQuality(_ quality: QualityLevel) {
        guard let context = renderContext, let particles = context.particles, quality != context.quality else { return }
        context.quality = quality
        qualityTask?.cancel()
        let fadeOut = beginFadeOut(particles)
        logger.info("Quality -> \(quality.rawValue, privacy: .public)")
        DevConsole.write("quality: \(quality.rawValue), fading out over \(String(format: "%.2f", fadeOut)) s")
        qualityTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(fadeOut))
            guard let self, !Task.isCancelled, let context = self.renderContext else { return }
            particles.reallocate(for: context.quality)
            self.displayManager?.reallocateTargets()
            self.beginFadeIn(particles)
            DevConsole.write("quality: \(context.quality.rawValue) applied (\(particles.count) particles), fading in")
        }
    }

    /// Region change sequence (docs/location-and-regions.md): fade the scene out over 1.5 s, swap the region and
    /// field, clear the trails, re-seed the particles, fade in over 1.5 s.
    private func transition(to candidate: Region, field: FieldForecast?) {
        guard let particles = renderContext?.particles else {
            applyRegion(candidate)
            fieldSource?.setForecast(field)
            return
        }
        transitionTask?.cancel()
        targetRegion = candidate
        let fadeOut = beginFadeOut(particles)
        DevConsole.write(String(format: "region change: fading out over %.2f s", fadeOut))
        transitionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(fadeOut))
            guard let self, !Task.isCancelled else { return }
            self.applyRegion(candidate)
            self.fieldSource?.setForecast(field)
            particles.seed(base: UInt32.random(in: 0...UInt32.max))
            self.displayManager?.clearTrails()
            self.beginFadeIn(particles)
            DevConsole.write("region change: swapped, fading in")
            try? await Task.sleep(for: .seconds(SceneFade.regionChangeSeconds + 2))
            guard !Task.isCancelled else { return }
            self.mirrorWallpaper(reason: "region changed")
        }
    }

    /// "12.97°N 77.59°E" (docs/app-and-settings.md, Config file).
    static func coordinateText(_ c: Coordinate) -> String {
        String(format: "%.2f°%@ %.2f°%@", abs(c.latitude), c.latitude >= 0 ? "N" : "S",
               abs(c.longitude), c.longitude >= 0 ? "E" : "W")
    }

    /// The default plain-text editor, falling back to TextEdit.
    private func openConfig() {
        guard let url = configStore?.url else { return }
        let workspace = NSWorkspace.shared
        let editor = workspace.urlForApplication(toOpen: .plainText)
            ?? URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        workspace.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }

    private func revealConfig() {
        guard let url = configStore?.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// `--dev` Debug Panel. Settings apply immediately; read-outs update once a second while open.
    private func showDebugPanel() {
        if debugPanel == nil {
            let panel = DebugPanelController()
            panel.settings.onChange = { [weak self] in self?.applyDebugSettings() }
            panel.settings.onJumpToNextHour = { [weak self, weak panel] in
                guard let field = self?.fieldSource?.forecast, let settings = panel?.settings else { return }
                // The next forecast hour after the real now, minus 10 s.
                let now = Date()
                guard let next = field.times.first(where: { $0 > now }) else { return }
                settings.clockOffset = next.timeIntervalSince(now) - 10
            }
            panel.onOpen = { [weak self] in self?.startDebugStats() }
            panel.onClose = { [weak self] in self?.stopDebugStats() }
            debugPanel = panel
        }
        debugPanel?.show()
    }

    private func applyDebugSettings() {
        guard let settings = debugPanel?.settings else { return }
        if let mood = settings.mood { fieldSource?.setMood(mood) }
        fieldSource?.setMoodOverride(settings.mood != nil)
        if fieldSource?.clockOffset != settings.clockOffset { fieldSource?.clockOffset = settings.clockOffset }
        let testPlace = settings.testLocation.coordinate.map {
            ResolvedPlace(displayName: settings.testLocation.rawValue, coordinate: $0)
        }
        if testPlace != debugPlace {
            debugPlace = testPlace
            updateRegion()
            updateStatusLine()
        }
        updateSun()
        renderContext?.particles?.isFrozen = settings.freeze
        windDebug?.isEnabled = settings.showWindField
        weatherProvider.offline = settings.simulateOffline
        if !settings.simulateOffline { weather.fetchIfOverdue() }
        DevConsole.write("debug: mood \(settings.mood?.rawValue ?? "live"), location \(settings.testLocation.rawValue), "
            + "time \(settings.overrideTime ? String(settings.solarHour) : "now"), freeze \(settings.freeze), "
            + "wind field \(settings.showWindField)")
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

    /// Leaves a final still as the system wallpaper, then exits.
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
