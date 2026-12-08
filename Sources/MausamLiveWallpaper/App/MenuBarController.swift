import AppKit

/// Status item with the `wind` SF Symbol and the menu (docs/app-and-settings.md, Menu bar).
@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private let pauseItem: NSMenuItem
    private let onTogglePause: () -> Void
    private let onQuit: () -> Void
    private let onShowDebugPanel: (() -> Void)?

    /// `onShowDebugPanel` is given only with `--dev` (docs/app-and-settings.md, Menu bar).
    init(onTogglePause: @escaping () -> Void, onQuit: @escaping () -> Void, onShowDebugPanel: (() -> Void)? = nil) {
        self.onTogglePause = onTogglePause
        self.onQuit = onQuit
        self.onShowDebugPanel = onShowDebugPanel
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
        if onShowDebugPanel != nil {
            let item = NSMenuItem(title: "Debug Panel...", action: #selector(showDebugPanel), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            menu.addItem(.separator())
        }
        menu.addItem(quit)
        statusItem.menu = menu
    }

    @objc private func showDebugPanel() { onShowDebugPanel?() }

    /// The title toggles between "Pause" and "Resume".
    func setUserPaused(_ paused: Bool) {
        pauseItem.title = paused ? "Resume" : "Pause"
    }

    @objc private func togglePause() { onTogglePause() }

    @objc private func quit() { onQuit() }
}
