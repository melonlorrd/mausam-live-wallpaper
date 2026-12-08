import AppKit

/// Status item with the `wind` SF Symbol and the menu (docs/app-and-settings.md, Menu bar).
@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private let pauseItem: NSMenuItem
    private let onTogglePause: () -> Void
    private let onQuit: () -> Void
    private let onToggleWindDebug: (() -> Void)?
    private var windDebugItem: NSMenuItem?

    /// `onToggleWindDebug` is given only with `--dev`; it adds a developer item until the Debug Panel (task 2.6).
    init(onTogglePause: @escaping () -> Void, onQuit: @escaping () -> Void, onToggleWindDebug: (() -> Void)? = nil) {
        self.onTogglePause = onTogglePause
        self.onQuit = onQuit
        self.onToggleWindDebug = onToggleWindDebug
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "wind", accessibilityDescription: AppInfo.name)
        }

        pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
        let quit = NSMenuItem(title: "Quit \(AppInfo.name)", action: #selector(quit), keyEquivalent: "q")
        pauseItem.target = self
        quit.target = self

        let menu = NSMenu()
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        if onToggleWindDebug != nil {
            let item = NSMenuItem(title: "Show Wind Field", action: #selector(toggleWindDebug), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            menu.addItem(.separator())
            windDebugItem = item
        }
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func setWindDebug(_ shown: Bool) {
        windDebugItem?.state = shown ? .on : .off
    }

    @objc private func toggleWindDebug() { onToggleWindDebug?() }

    /// The title toggles between "Pause" and "Resume".
    func setUserPaused(_ paused: Bool) {
        pauseItem.title = paused ? "Resume" : "Pause"
    }

    @objc private func togglePause() { onTogglePause() }

    @objc private func quit() { onQuit() }
}
