import Testing
@testable import MausamLiveWallpaper

@Suite struct ArgumentParserTests {
    @Test func noArgumentsRuns() {
        #expect(ArgumentParser.parse([]) == .success(ParsedArguments()))
    }

    @Test func versionHelpAndCheck() {
        #expect(ArgumentParser.parse(["--version"]) == .success(ParsedArguments(command: .version)))
        #expect(ArgumentParser.parse(["--help"]) == .success(ParsedArguments(command: .help)))
        #expect(ArgumentParser.parse(["check"]) == .success(ParsedArguments(command: .check)))
    }

    @Test func devAndResources() {
        let expected = ParsedArguments(command: .run, dev: true, resourcesPath: "/tmp/r")
        #expect(ArgumentParser.parse(["--dev", "--resources", "/tmp/r"]) == .success(expected))
    }

    @Test func badUsage() {
        #expect(ArgumentParser.parse(["--nope"]) == .failure(.unknownArgument("--nope")))
        #expect(ArgumentParser.parse(["--resources"]) == .failure(.missingValue("--resources")))
    }
}
