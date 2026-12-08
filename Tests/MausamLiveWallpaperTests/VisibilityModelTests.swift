import Testing
@testable import MausamLiveWallpaper

@Suite struct VisibilityModelTests {
    @Test func runsByDefault() {
        #expect(VisibilityModel().renderState() == .running(framesPerSecond: 30, quality: .balanced))
    }

    @Test func eachReasonPauses() {
        let cases: [(WritableKeyPath<VisibilityModel, Bool>, PauseReason)] = [
            (\.userPaused, .userPaused),
            (\.allWindowsOccluded, .occluded),
            (\.displayAsleep, .displayAsleep),
            (\.screenLocked, .screenLocked),
            (\.systemSleep, .systemSleep),
            (\.thermalCritical, .thermalCritical),
        ]
        for (keyPath, reason) in cases {
            var model = VisibilityModel()
            model[keyPath: keyPath] = true
            #expect(model.renderState() == .paused(reason))
            model[keyPath: keyPath] = false
            #expect(model.renderState().isRunning)
        }
    }

    @Test func staysPausedUntilEveryReasonClears() {
        var model = VisibilityModel(userPaused: true, screenLocked: true)
        #expect(model.renderState() == .paused(.screenLocked))
        model.screenLocked = false
        #expect(model.renderState() == .paused(.userPaused))
        model.userPaused = false
        #expect(model.renderState().isRunning)
    }

    @Test func systemSleepWinsOverOthers() {
        let model = VisibilityModel(allWindowsOccluded: true, displayAsleep: true, systemSleep: true)
        #expect(model.renderState() == .paused(.systemSleep))
    }
}
