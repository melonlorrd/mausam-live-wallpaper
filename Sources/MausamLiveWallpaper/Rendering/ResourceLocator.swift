import Foundation

/// Finds the `Resources/` folder (docs/build.md, Resource lookup).
enum ResourceLocator {
    /// Order: `--resources`; `Resources/` next to the executable (symlinks resolved); for dev runs, the
    /// `Resources/` of the package that contains `sourceFilePath`. A given `--resources` that is not a
    /// folder is an error, not a reason to keep looking.
    static func locate(
        override: String?,
        executableURL: URL?,
        sourceFilePath: String = #filePath,
        isDirectory: (URL) -> Bool = ResourceLocator.isDirectory
    ) -> URL? {
        if let override {
            let url = URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
            return isDirectory(url) ? url : nil
        }
        if let executableURL {
            let candidate = executableURL.resolvingSymlinksInPath()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources", isDirectory: true)
            if isDirectory(candidate) { return candidate }
        }
        var folder = URL(fileURLWithPath: sourceFilePath).deletingLastPathComponent()
        while folder.path != "/" {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("Package.swift").path) {
                let candidate = folder.appendingPathComponent("Resources", isDirectory: true)
                return isDirectory(candidate) ? candidate : nil
            }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }
}
