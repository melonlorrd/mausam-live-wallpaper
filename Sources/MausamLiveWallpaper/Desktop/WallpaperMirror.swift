import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers
import os

/// Sets a still of the live frame as the system wallpaper, so Mission Control thumbnails of other Spaces,
/// login and restarts look like the live view (docs/desktop-integration.md, System wallpaper).
/// Works outside the render loop: it renders its own offscreen frame, never reads a drawable.
@MainActor
final class WallpaperMirror {
    static let interval: Duration = .seconds(300)

    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "wallpaper")
    private let context: RenderContext
    private let stillsFolder = AppPaths.cacheDirectory.appendingPathComponent(WallpaperMirrorRules.stillsFolderName, isDirectory: true)
    /// Last still per display: its pixel size and signature. A new size always gets a new still.
    private var lastStills: [CGDirectDisplayID: (width: Int, height: Int, signature: [UInt8])] = [:]
    private var isMirroring = false
    private var isPending = false
    private var timer: Task<Void, Never>?
    /// The still last set on each display, for bringing other Spaces up to date.
    private var latestStill: [CGDirectDisplayID: URL] = [:]
    private var spaceObserver: NSObjectProtocol?
    private var spaceRefreshTask: Task<Void, Never>?
    /// `mirrorSystemWallpaper` from the config. Turning it off stops mirroring; nothing is restored automatically.
    var isEnabled = true

    init(context: RenderContext) {
        self.context = context
    }

    /// Mirrors every `interval` while `isRendering` says the wallpaper is live.
    func startTimer(isRendering: @escaping @MainActor () -> Bool) {
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.interval)
                guard let self, isRendering() else { continue }
                await self.mirror(reason: "timer")
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        spaceRefreshTask?.cancel()
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
    }

    /// `setDesktopImageURL` changes only the current Space, so each Space gets the latest still when visited.
    /// Waits 1 s so quick swipes across several Spaces cost one refresh.
    func startSpaceRefresh() {
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.spaceRefreshTask?.cancel()
                self.spaceRefreshTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    self?.refreshCurrentSpace()
                }
            }
        }
    }

    private func refreshCurrentSpace() {
        // A running mirror sets the current Space itself.
        guard isEnabled, !isMirroring else { return }
        let workspace = NSWorkspace.shared
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            let current = workspace.desktopImageURL(for: screen)
            let url: URL
            switch WallpaperMirrorRules.spaceRefresh(for: displayID, current: current, latest: latestStill[displayID]) {
            case .none:
                continue
            case .set(let name):
                url = stillsFolder.appendingPathComponent(name)
            case .clone(let from, let to):
                url = stillsFolder.appendingPathComponent(to)
                do {
                    // A clone on APFS: no pixel data is copied.
                    try? FileManager.default.removeItem(at: url)
                    try FileManager.default.copyItem(at: stillsFolder.appendingPathComponent(from), to: url)
                } catch {
                    logger.error("Display \(displayID): could not clone the still: \(error.localizedDescription, privacy: .public)")
                    continue
                }
            }
            set(url, on: screen, displayID: displayID, current: current, reason: "space changed")
        }
    }

    /// Records the user's own wallpaper of this Space first, so `restore-wallpaper` can put it back.
    @discardableResult
    private func set(_ url: URL, on screen: NSScreen, displayID: CGDirectDisplayID, current: URL?, reason: String) -> Bool {
        let workspace = NSWorkspace.shared
        if let current {
            recordOriginal([displayID: Self.wallpaper(current, options: workspace.desktopImageOptions(for: screen))])
        }
        do {
            try workspace.setDesktopImageURL(url, for: screen, options: [
                .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
                .allowClipping: true,
            ])
        } catch {
            logger.error("Display \(displayID): wallpaper mirror failed: \(error.localizedDescription, privacy: .public)")
            DevConsole.write("display \(displayID): wallpaper mirror failed: \(error)")
            return false
        }
        latestStill[displayID] = url
        logger.info("Display \(displayID): wallpaper set to \(url.lastPathComponent, privacy: .public) (\(reason, privacy: .public))")
        DevConsole.write("display \(displayID): wallpaper set to \(url.lastPathComponent) (\(reason))")
        return true
    }

    /// Requests during a run are merged into one more run afterwards.
    func mirror(reason: String) async {
        guard isEnabled, context.isReady else { return }
        if isMirroring {
            isPending = true
            return
        }
        isMirroring = true
        defer { isMirroring = false }
        repeat {
            isPending = false
            for screen in NSScreen.screens {
                await mirror(screen, reason: reason)
            }
        } while isPending
    }

    private func mirror(_ screen: NSScreen, reason: String) async {
        guard let displayID = screen.displayID else { return }
        let width = Int((screen.frame.width * screen.backingScaleFactor).rounded())
        let height = Int((screen.frame.height * screen.backingScaleFactor).rounded())
        guard let targets = context.latestTargets(displayID), let uniforms = context.particles?.uniforms,
              let frame = await renderFrame(width: width, height: height, uniforms: uniforms, targets: targets) else {
            logger.error("Display \(displayID): could not render a still")
            return
        }
        let signature = WallpaperMirrorRules.signature(bgra: frame.bytes, width: width, height: height, bytesPerRow: width * 4)
        if let previous = lastStills[displayID], previous.width == width, previous.height == height,
           WallpaperMirrorRules.difference(previous.signature, signature) < WallpaperMirrorRules.minimumDifference {
            DevConsole.write("display \(displayID): frame unchanged since last still, skipped (\(reason))")
            return
        }

        let workspace = NSWorkspace.shared
        let current = workspace.desktopImageURL(for: screen)
        let url = stillsFolder.appendingPathComponent(WallpaperMirrorRules.nextStillName(for: displayID, current: current))
        let colorSpace = CGColorSpace(name: DesktopWindowController.colorSpaceName)
        do {
            try FileManager.default.createDirectory(at: stillsFolder, withIntermediateDirectories: true)
            try await Task.detached(priority: .utility) {
                try Self.writePNG(frame, width: width, height: height, colorSpace: colorSpace, to: url)
            }.value
        } catch {
            logger.error("Display \(displayID): could not write the still: \(error.localizedDescription, privacy: .public)")
            DevConsole.write("display \(displayID): could not write the still: \(error)")
            return
        }
        if set(url, on: screen, displayID: displayID, current: current, reason: reason) {
            lastStills[displayID] = (width, height, signature)
        }
    }

    /// A rendered still in a shared Metal buffer. It is read in place (signature, PNG encoding) and never
    /// copied to the heap: malloc keeps freed 24 MB blocks cached in the footprint, while the
    /// buffer's memory goes back to the system when it is released.
    struct Still: @unchecked Sendable {  // read-only once rendered
        let buffer: MTLBuffer
        let length: Int
        var bytes: UnsafeRawBufferPointer { UnsafeRawBufferPointer(start: buffer.contents(), count: length) }
    }

    /// Draws one frame into a private texture and copies it to a CPU-readable buffer; the texture lives
    /// only for this call.
    private func renderFrame(width: Int, height: Int, uniforms: FrameUniforms,
                             targets: (trail: MTLTexture, glow: MTLTexture, cloud: MTLTexture)) async -> Still? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: DesktopWindowController.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .private
        let bytesPerRow = width * 4
        guard let texture = context.device.makeTexture(descriptor: descriptor),
              let readback = context.device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared),
              let commandBuffer = context.queue.makeCommandBuffer() else { return nil }

        let renderPass = MTLRenderPassDescriptor()
        renderPass.colorAttachments[0].texture = texture
        renderPass.colorAttachments[0].loadAction = .clear
        renderPass.colorAttachments[0].clearColor = DesktopWindowController.backgroundColour
        renderPass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) else { return nil }
        let display = context.displayUniforms(drawable: CGSize(width: width, height: height),
                                              trail: CGSize(width: targets.trail.width, height: targets.trail.height))
        context.encodeScene(into: encoder, frame: uniforms, display: display, trail: targets.trail, glow: targets.glow,
                            cloud: targets.cloud, includeDebug: false)
        encoder.endEncoding()

        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: readback, destinationOffset: 0, destinationBytesPerRow: bytesPerRow,
                  destinationBytesPerImage: bytesPerRow * height)
        blit.endEncoding()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            commandBuffer.addCompletedHandler { _ in continuation.resume() }
            commandBuffer.commit()
        }
        guard commandBuffer.status == .completed else { return nil }
        return Still(buffer: readback, length: bytesPerRow * height)
    }

    private nonisolated static func writePNG(
        _ still: Still, width: Int, height: Int, colorSpace: CGColorSpace?, to url: URL
    ) throws {
        struct WriteError: Error {}
        // BGRA in memory is 32-bit little-endian ARGB; alpha is always 1.
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(dataInfo: nil, data: still.buffer.contents(), size: still.length, releaseData: { _, _, _ in }),
              let space = colorSpace,
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space, bitmapInfo: bitmapInfo, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw WriteError() }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw WriteError() }
    }

    // MARK: Original wallpaper

    private static var recordURL: URL {
        AppPaths.cacheDirectory.appendingPathComponent(WallpaperMirrorRules.originalRecordName)
    }

    private static func wallpaper(_ url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any]?) -> WallpaperMirrorRules.Wallpaper {
        .init(url: url.absoluteString,
              scaling: (options?[.imageScaling] as? NSNumber)?.intValue,
              allowClipping: (options?[.allowClipping] as? NSNumber)?.boolValue)
    }

    private func recordOriginal(_ current: [CGDirectDisplayID: WallpaperMirrorRules.Wallpaper]) {
        let existing = Self.loadRecord() ?? .init()
        let updated = WallpaperMirrorRules.updatedRecord(existing, current: current, stillsFolder: stillsFolder)
        guard updated != existing else { return }
        do {
            try FileManager.default.createDirectory(at: AppPaths.cacheDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: Self.recordURL, options: .atomic)
            logger.info("Recorded the user's wallpaper for restore")
        } catch {
            logger.error("Could not record the user's wallpaper: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func loadRecord() -> WallpaperMirrorRules.OriginalRecord? {
        guard let data = try? Data(contentsOf: recordURL) else { return nil }
        return try? JSONDecoder().decode(WallpaperMirrorRules.OriginalRecord.self, from: data)
    }

    /// `restore-wallpaper`: puts back the recorded wallpapers, then forgets them. Returns an exit code.
    static func restore() -> Int32 {
        guard let record = loadRecord() else {
            print("No recorded wallpaper; nothing to restore.")
            return ExitCode.success
        }
        var failed = false
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID, let wallpaper = record.wallpaper(for: displayID),
                  let url = URL(string: wallpaper.url) else { continue }
            var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let scaling = wallpaper.scaling { options[.imageScaling] = NSNumber(value: scaling) }
            if let allowClipping = wallpaper.allowClipping { options[.allowClipping] = NSNumber(value: allowClipping) }
            guard FileManager.default.fileExists(atPath: url.path) else {
                print("Display \(displayID): \(url.path) no longer exists; left unchanged.")
                continue
            }
            do {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
                print("Display \(displayID): restored \(url.path)")
            } catch {
                failed = true
                print("Display \(displayID): could not restore \(url.path): \(error.localizedDescription)")
            }
        }
        if failed { return ExitCode.restoreFailed }
        try? FileManager.default.removeItem(at: recordURL)
        return ExitCode.success
    }
}
