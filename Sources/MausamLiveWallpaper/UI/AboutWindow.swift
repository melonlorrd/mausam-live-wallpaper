import AppKit

/// docs/app-and-settings.md, About window: name, version, data credits and the config path. AppKit only
/// (SwiftUI is reserved for the Debug Panel).
@MainActor
final class AboutWindowController {
    static let credits = [
        "Map data from Natural Earth (public domain)",
        "Night lights: NASA Earth Observatory (public domain)",
    ]
    static let weatherCredit = "Weather data by Open-Meteo.com (CC BY 4.0)"
    static let weatherURL = URL(string: "https://open-meteo.com/")

    private var window: NSWindow?
    private let configPath: () -> String

    init(configPath: @escaping () -> String) {
        self.configPath = configPath
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        // An accessory app has to activate itself for its window to come to the front.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let icon = NSImageView(image: NSImage(systemSymbolName: "wind", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 40, weight: .light)
        let name = label(AppInfo.name, font: .boldSystemFont(ofSize: 15))
        let version = label("Version \(AppInfo.version)", font: .systemFont(ofSize: 11), colour: .secondaryLabelColor)

        let weather = label("", font: .systemFont(ofSize: 12))
        let text = NSMutableAttributedString(string: Self.weatherCredit, attributes: [.font: NSFont.systemFont(ofSize: 12),
                                                                                       .foregroundColor: NSColor.labelColor])
        if let url = Self.weatherURL, let range = Self.weatherCredit.range(of: "Open-Meteo.com") {
            text.addAttribute(.link, value: url, range: NSRange(range, in: Self.weatherCredit))
        }
        weather.attributedStringValue = text
        weather.isSelectable = true
        weather.allowsEditingTextAttributes = true  // makes the link clickable in a label

        let credits = Self.credits.map { label($0, font: .systemFont(ofSize: 12)) }
        let configTitle = label("Config file", font: .systemFont(ofSize: 11), colour: .secondaryLabelColor)
        let path = label(configPath(), font: .monospacedSystemFont(ofSize: 11, weight: .regular))
        path.isSelectable = true
        path.lineBreakMode = .byTruncatingMiddle

        let stack = NSStackView(views: [icon, name, version, spacer(), weather] + credits + [spacer(), configTitle, path])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        path.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "About \(AppInfo.name)"
        window.isReleasedWhenClosed = false
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            // The safe area excludes the title bar when the content runs underneath it (glass).
            stack.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
        ])
        if #available(macOS 26, *) {
            Self.applyGlass(to: window, content: container)
        } else {
            window.contentView = container
        }
        window.center()
        return window
    }

    /// Liquid Glass: a clear window whose whole content, title bar area included, is one glass pane,
    /// so the live wallpaper shows through.
    @available(macOS 26, *)
    private static func applyGlass(to window: NSWindow, content: NSView) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        let glass = NSGlassEffectView()
        // Square glass: the window clips it to the system corner shape. Any own radius leaves a gap.
        glass.cornerRadius = 0
        glass.contentView = content
        window.contentView = glass
    }

    private func label(_ text: String, font: NSFont, colour: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = colour
        label.alignment = .center
        return label
    }

    private func spacer() -> NSView {
        let view = NSView()
        view.heightAnchor.constraint(equalToConstant: 8).isActive = true
        return view
    }
}
