import AppKit

/// Status item with the `wind` SF Symbol and the menu (docs/app-and-settings.md, Menu bar). No item
/// changes a setting (rule 8); the config file is the only place settings live.
@MainActor
final class MenuBarController {
    struct Actions {
        var togglePause: () -> Void
        var openConfig: () -> Void
        var revealConfig: () -> Void
        var reloadConfig: () -> Void
        var showAbout: () -> Void
        /// Given only with `--dev`.
        var showDebugPanel: (() -> Void)?
        var quit: () -> Void
    }

    private let statusItem: NSStatusItem
    private let statusLine: NSMenuItem
    private let pauseItem: NSMenuItem
    private let actions: Actions

    init(actions: Actions) {
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "wind", accessibilityDescription: AppInfo.name)
        }
        statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        menu.addItem(item("Open Config File", #selector(openConfig)))
        menu.addItem(item("Reveal Config in Finder", #selector(revealConfig)))
        menu.addItem(item("Reload Config", #selector(reloadConfig)))
        menu.addItem(.separator())
        menu.addItem(item("About \(AppInfo.name)", #selector(showAbout)))
        if actions.showDebugPanel != nil {
            menu.addItem(item("Debug Panel...", #selector(showDebugPanel)))
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit \(AppInfo.name)", #selector(quit), key: "q"))
        pauseItem.target = self
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// The disabled first line, e.g. "Set a location in config.json".
    func setStatus(_ text: String) {
        statusLine.title = text
    }

    /// The title toggles between "Pause" and "Resume".
    func setUserPaused(_ paused: Bool) {
        pauseItem.title = paused ? "Resume" : "Pause"
    }

    @objc private func togglePause() { actions.togglePause() }
    @objc private func openConfig() { actions.openConfig() }
    @objc private func revealConfig() { actions.revealConfig() }
    @objc private func reloadConfig() { actions.reloadConfig() }
    @objc private func showAbout() { actions.showAbout() }
    @objc private func showDebugPanel() { actions.showDebugPanel?() }
    @objc private func quit() { actions.quit() }
}
