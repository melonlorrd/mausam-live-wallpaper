import AppKit
import MetalKit
import os

/// One borderless window per screen, at desktop level, showing an `MTKView`.
/// Configuration follows docs/desktop-integration.md (Window configuration).
@MainActor
final class DesktopWindowController {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "desktop")
    private let window: NSWindow
    private let metalView: MTKView
    private let renderer: DisplayRenderer

    /// Drawable format of every desktop view (docs/desktop-integration.md); passes build pipelines for it.
    static let pixelFormat: MTLPixelFormat = .bgra8Unorm

    /// Shown until shaders are ready: night `bgTop` #05080F from docs/visual-design.md.
    static let backgroundColour = MTLClearColor(red: 5.0 / 255, green: 8.0 / 255, blue: 15.0 / 255, alpha: 1)

    /// Colour space of the drawn values; wallpaper stills are tagged with the same one so they match (D31).
    static let colorSpaceName = CGColorSpace.sRGB

    init(screen: NSScreen, context: RenderContext) {
        let metalView = MTKView(frame: CGRect(origin: .zero, size: screen.frame.size), device: context.device)
        metalView.colorPixelFormat = Self.pixelFormat
        metalView.clearColor = Self.backgroundColour
        metalView.colorspace = CGColorSpace(name: Self.colorSpaceName)
        metalView.framebufferOnly = true
        metalView.enableSetNeedsDisplay = false
        metalView.autoResizeDrawable = true
        metalView.preferredFramesPerSecond = 30
        metalView.isPaused = true  // DisplayManager starts it according to RenderState
        // Two drawables instead of three save one full-screen surface (~24 MB on a 3024x1964 display); at
        // 30 fps with a few ms of GPU work per frame the third buys nothing (docs/performance.md).
        (metalView.layer as? CAMetalLayer)?.maximumDrawableCount = 2

        let renderer = DisplayRenderer(context: context)
        metalView.delegate = renderer

        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.setFrame(screen.frame, display: true)
        window.contentView = metalView
        window.orderFront(nil)  // never makeKey or activate
        // MTKView only reports later size changes; size the per-display textures for the current one.
        renderer.mtkView(metalView, drawableSizeWillChange: metalView.drawableSize)

        self.window = window
        self.metalView = metalView
        self.renderer = renderer
        logger.info("Desktop window created, frame \(NSStringFromRect(screen.frame), privacy: .public)")
    }

    /// How long a window must stay occluded before rendering stops. Mission Control and Space
    /// transitions flip the state several times within a fraction of a second (decision D30).
    static let occlusionGrace: Duration = .seconds(1)

    /// Starts false: `occlusionState` is empty until AppKit has reported once, which must not count as covered.
    /// Becomes true only after `occlusionGrace` of continuous occlusion, and false immediately.
    private(set) var isOccluded = false
    var onOcclusionChange: (() -> Void)?
    private var pendingOcclusion: Task<Void, Never>?

    /// Set by `DisplayManager` from the window-list fallback (`ScreenCoverage`).
    private(set) var coveredByWindows = false

    var isRawOccluded: Bool { coveredByWindows || !window.occlusionState.contains(.visible) }

    func setCoveredByWindows(_ covered: Bool) {
        guard covered != coveredByWindows else { return }
        coveredByWindows = covered
        refreshOcclusion()
    }

    /// Call from `didChangeOcclusionStateNotification`.
    func refreshOcclusion() {
        if !isRawOccluded {
            pendingOcclusion?.cancel()
            pendingOcclusion = nil
            setOccluded(false)
        } else if !isOccluded, pendingOcclusion == nil {
            pendingOcclusion = Task { [weak self] in
                try? await Task.sleep(for: Self.occlusionGrace)
                guard let self, !Task.isCancelled else { return }
                self.pendingOcclusion = nil
                if self.isRawOccluded { self.setOccluded(true) }
            }
        }
    }

    private func setOccluded(_ occluded: Bool) {
        guard occluded != isOccluded else { return }
        isOccluded = occluded
        onOcclusionChange?()
    }

    var frameCount: Int { renderer.frameCount }

    var latestTargets: (trail: MTLTexture, glow: MTLTexture, cloud: MTLTexture)? { renderer.latestTargets }

    func clearTrails() { renderer.clearTrails() }

    func reallocateTargets() { renderer.reallocateTargets(for: metalView) }

    func attachOverlay(_ overlay: OverlayView) { overlay.attach(to: metalView) }

    /// Frames come from our own display link, not MTKView's: MTKView's link fires on every refresh (120 Hz on
    /// ProMotion) and skips to reach 30 fps, waking the app four times as often (docs/performance.md, task 6.2).
    /// A link limited to the frame rate is called only that often and lets the display lower its refresh.
    private lazy var ticker = FrameTicker { [weak self] in self?.metalView.draw() }
    private var displayLink: CADisplayLink?

    /// Paused: the display link stops, so no frames are drawn at all.
    func setRendering(_ rendering: Bool, framesPerSecond: Int) {
        guard rendering else {
            displayLink?.isPaused = true
            return
        }
        metalView.preferredFramesPerSecond = framesPerSecond  // read by the renderer for its step timing
        let link = displayLink ?? metalView.displayLink(target: ticker, selector: #selector(FrameTicker.tick))
        if displayLink == nil {
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        let rate = Float(framesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.isPaused = false
    }

    func updateFrame(to screen: NSScreen) {
        guard window.frame != screen.frame else { return }
        window.setFrame(screen.frame, display: true)
        logger.info("Desktop window resized to \(NSStringFromRect(screen.frame), privacy: .public)")
    }

    func close() {
        pendingOcclusion?.cancel()
        onOcclusionChange = nil
        displayLink?.invalidate()
        displayLink = nil
        metalView.isPaused = true
        metalView.delegate = nil
        window.orderOut(nil)
        window.contentView = nil
    }
}

/// Target of the display link (needs an Objective-C selector); holds only a closure, so the link's strong
/// reference to its target never keeps the window controller alive.
@MainActor
final class FrameTicker: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func tick() { action() }
}
