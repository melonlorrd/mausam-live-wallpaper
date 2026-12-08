import Foundation
import os

/// Reads and watches `config.json` (docs/app-and-settings.md, Config file). The only write it ever makes
/// is creating the default file when none exists (rule 8).
@MainActor
final class ConfigStore {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "config")
    let url: URL
    private let defaultFile: URL
    private(set) var configuration = AppConfiguration()
    /// Shown in the status line while the file cannot be parsed; nil when it is fine.
    private(set) var errorMessage: String?
    /// Called with the new and the previous configuration whenever a reload changes something.
    var onChange: ((AppConfiguration, AppConfiguration) -> Void)?
    /// Called whenever `errorMessage` changes.
    var onStatusChange: (() -> Void)?

    private var watcher: DispatchSourceFileSystemObject?
    private var debounce: Task<Void, Never>?
    private var rewatchTimer: Task<Void, Never>?
    private var reportedWarnings: Set<String> = []

    static let debounceInterval: Duration = .milliseconds(300)

    /// `$XDG_CONFIG_HOME/mausam-live-wallpaper/config.json`, else `~/.config/...`.
    static func configURL(environment: [String: String], home: URL) -> URL {
        let base = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".config", isDirectory: true)
        return base.appendingPathComponent(AppInfo.executableName, isDirectory: true).appendingPathComponent("config.json")
    }

    init(url: URL, defaultFile: URL) {
        self.url = url
        self.defaultFile = defaultFile
    }

    /// Creates the default file if missing, loads, and starts watching. Never calls `onChange` itself:
    /// the caller applies `configuration` once.
    func start() {
        createDefaultIfMissing()
        load(notify: false)
        watch()
        // If the folder was deleted, watch again once it is back.
        rewatchTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.watchIfNeeded()
            }
        }
    }

    func stop() {
        watcher?.cancel()
        watcher = nil
        debounce?.cancel()
        rewatchTimer?.cancel()
    }

    /// Menu "Reload Config": read now.
    func reload() {
        watchIfNeeded()
        load(notify: true)
    }

    private func createDefaultIfMissing() {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: defaultFile, to: url)
            logger.info("Created default config at \(self.url.path, privacy: .public)")
        } catch {
            logger.error("Could not create the default config: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func load(notify: Bool) {
        guard let data = try? Data(contentsOf: url) else {
            // A missing file means defaults, like an empty one.
            apply(AppConfiguration(), warnings: [], notify: notify)
            setError(nil)
            return
        }
        switch ConfigParser.parse(data) {
        case .success(let parsed):
            apply(parsed.configuration, warnings: parsed.warnings, notify: notify)
            setError(nil)
        case .failure(.unparsable(let line, let message)):
            // Keep the previous configuration (defaults on first load).
            logger.error("Config unparsable, keeping previous settings: \(message, privacy: .public)")
            DevConsole.write("config unparsable, keeping previous settings: \(message)")
            setError(line.map { "Config error: line \($0). Using previous settings" } ?? "Config error. Using previous settings")
        }
    }

    private func apply(_ new: AppConfiguration, warnings: [String], notify: Bool) {
        for warning in warnings where !reportedWarnings.contains(warning) {
            reportedWarnings.insert(warning)
            logger.warning("Config: \(warning, privacy: .public)")
            DevConsole.write("config: \(warning)")
        }
        let old = configuration
        configuration = new
        guard notify, new != old else { return }
        logger.info("Config changed")
        DevConsole.write("config changed")
        onChange?(new, old)
    }

    private func setError(_ message: String?) {
        guard message != errorMessage else { return }
        errorMessage = message
        onStatusChange?()
    }

    // MARK: Watching

    /// Watches the folder, not the file: editors save by replacing the file.
    private func watch() {
        let folder = url.deletingLastPathComponent().path
        let descriptor = open(folder, O_EVTONLY)
        guard descriptor >= 0 else {
            logger.info("Config folder missing; will watch it once it exists")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if source.data.contains(.delete) || source.data.contains(.rename) {
                    // The folder itself went away; watch again when it is back.
                    self.watcher?.cancel()
                    self.watcher = nil
                }
                self.scheduleReload()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    private func watchIfNeeded() {
        guard watcher == nil, FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else { return }
        watch()
        scheduleReload()
    }

    /// Several events arrive for one save; read once they settle.
    private func scheduleReload() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: Self.debounceInterval)
            guard !Task.isCancelled else { return }
            self?.load(notify: true)
        }
    }
}
