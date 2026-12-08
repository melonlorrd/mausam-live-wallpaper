import Foundation
import Metal
import os

/// Compiles `Resources/Shaders/*.metal` at runtime, one `MTLLibrary` per file, with `Common.h` inlined
/// (D23, docs/build.md). With `--dev` it recompiles changed files and keeps the old library on errors.
@MainActor
final class ShaderLibrary {
    struct CompileError: Error, CustomStringConvertible {
        var file: String
        var message: String
        /// Compiler messages already start with the file name, thanks to the `#line` directives.
        var description: String { message.hasPrefix(file) ? message : "\(file): \(message)" }
    }

    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "shaders")
    private let device: MTLDevice
    private let directory: URL
    private var libraries: [String: MTLLibrary] = [:]
    private var modificationDates: [String: Date] = [:]
    private var watchTimer: DispatchSourceTimer?

    /// Called after a hot reload replaced at least one library, so passes can rebuild their pipelines.
    var onReload: (() -> Void)?

    init(device: MTLDevice, shadersDirectory: URL) {
        self.device = device
        self.directory = shadersDirectory
    }

    /// Compiles every shader file. Throws the first error; nothing is kept in that case.
    func loadAll() async throws {
        let dates = currentModificationDates()
        let common = try readSource(ShaderSource.commonHeaderName)
        var compiled: [String: MTLLibrary] = [:]
        for file in dates.keys.sorted() where file != ShaderSource.commonHeaderName {
            compiled[file] = try await compile(file, common: common)
        }
        libraries = compiled
        modificationDates = dates
        logger.info("Compiled \(compiled.count) shader files")
        DevConsole.write("compiled \(compiled.count) shader files")
    }

    /// Looks a function up by name across all files.
    func makeFunction(_ name: String) -> MTLFunction? {
        for file in libraries.keys.sorted() {
            if let function = libraries[file]?.makeFunction(name: name) { return function }
        }
        return nil
    }

    /// `--dev` hot reload: checks modification dates once per second (never from the render loop).
    func startWatching() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.reloadChanged() }
            }
        }
        timer.resume()
        watchTimer = timer
    }

    func stopWatching() {
        watchTimer?.cancel()
        watchTimer = nil
    }

    private var isReloading = false

    private func reloadChanged() async {
        guard !isReloading else { return }
        let dates = currentModificationDates()
        guard dates != modificationDates else { return }
        isReloading = true
        defer { isReloading = false }

        // A changed Common.h affects every file.
        let commonChanged = dates[ShaderSource.commonHeaderName] != modificationDates[ShaderSource.commonHeaderName]
        let changed = dates.keys.filter { file in
            file != ShaderSource.commonHeaderName && (commonChanged || dates[file] != modificationDates[file])
        }.sorted()
        // Remember the new dates even on failure, so a broken file is reported once per save.
        modificationDates = dates

        var replaced = 0
        do {
            let common = try readSource(ShaderSource.commonHeaderName)
            for file in changed {
                do {
                    libraries[file] = try await compile(file, common: common)
                    replaced += 1
                    logger.info("Reloaded \(file, privacy: .public)")
                    DevConsole.write("reloaded \(file)")
                } catch {
                    report(error)
                }
            }
        } catch {
            report(error)
        }
        for file in libraries.keys where dates[file] == nil {
            libraries[file] = nil
        }
        if replaced > 0 { onReload?() }
    }

    private func report(_ error: Error) {
        logger.error("Shader error, keeping previous version: \(String(describing: error), privacy: .public)")
        DevConsole.write("shader error, keeping previous version:\n\(error)")
    }

    private func compile(_ file: String, common: String) async throws -> MTLLibrary {
        let source = ShaderSource.inliningCommon(try readSource(file), fileName: file, common: common)
        do {
            return try await device.makeLibrary(source: source, options: nil)
        } catch {
            throw CompileError(file: file, message: error.localizedDescription)
        }
    }

    private func readSource(_ file: String) throws -> String {
        do {
            return try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
        } catch {
            throw CompileError(file: file, message: "cannot read: \(error.localizedDescription)")
        }
    }

    /// `.metal` files and `Common.h` in the shaders folder, by name.
    private func currentModificationDates() -> [String: Date] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        var dates: [String: Date] = [:]
        for url in urls where url.pathExtension == "metal" || url.lastPathComponent == ShaderSource.commonHeaderName {
            dates[url.lastPathComponent] = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
        }
        return dates
    }
}
