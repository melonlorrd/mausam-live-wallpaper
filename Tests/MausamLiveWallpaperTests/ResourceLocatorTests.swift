import Foundation
import Testing
@testable import MausamLiveWallpaper

@Suite struct ResourceLocatorTests {
    /// A fake file system: only these folders exist.
    private func directories(_ paths: String...) -> (URL) -> Bool {
        let set = Set(paths)
        return { set.contains($0.standardizedFileURL.path) }
    }

    @Test func overrideWins() {
        let url = ResourceLocator.locate(
            override: "/custom/Resources", executableURL: URL(fileURLWithPath: "/opt/app/bin/tool"),
            isDirectory: directories("/custom/Resources", "/opt/app/bin/Resources"))
        #expect(url?.path == "/custom/Resources")
    }

    @Test func missingOverrideIsAnError() {
        let url = ResourceLocator.locate(
            override: "/nope", executableURL: URL(fileURLWithPath: "/opt/app/bin/tool"),
            isDirectory: directories("/opt/app/bin/Resources"))
        #expect(url == nil)
    }

    @Test func nextToExecutable() {
        let url = ResourceLocator.locate(
            override: nil, executableURL: URL(fileURLWithPath: "/opt/app/bin/tool"),
            isDirectory: directories("/opt/app/bin/Resources"))
        #expect(url?.path == "/opt/app/bin/Resources")
    }

    @Test func devRunFindsPackageResources() throws {
        // Uses the real package: this test file lives inside it.
        let url = try #require(ResourceLocator.locate(override: nil, executableURL: URL(fileURLWithPath: "/nonexistent/tool")))
        #expect(url.lastPathComponent == "Resources")
        #expect(FileManager.default.fileExists(atPath: url.appendingPathComponent("Shaders/Common.h").path))
    }
}
