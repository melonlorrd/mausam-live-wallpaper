import Foundation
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
        ]
        for (keyPath, reason) in cases {
            var model = VisibilityModel()
            model[keyPath: keyPath] = true
            #expect(model.renderState() == .paused(reason))
            model[keyPath: keyPath] = false
            #expect(model.renderState().isRunning)
        }
    }

    @Test func thermalCriticalPauses() {
        #expect(VisibilityModel(thermalState: .critical).renderState() == .paused(.thermalCritical))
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

    /// docs/performance.md, Adaptive behaviour.
    @Test func powerTable() {
        func state(_ change: (inout VisibilityModel) -> Void) -> RenderState {
            var model = VisibilityModel(configuredQuality: .high)
            change(&model)
            return model.renderState()
        }
        #expect(state { _ in } == .running(framesPerSecond: 30, quality: .high))
        #expect(state { $0.onBattery = true } == .running(framesPerSecond: 20, quality: .high))
        #expect(state { $0.lowPowerMode = true } == .running(framesPerSecond: 15, quality: .low))
        #expect(state { $0.onBattery = true; $0.lowPowerMode = true } == .running(framesPerSecond: 15, quality: .low))
        #expect(state { $0.thermalState = .fair } == .running(framesPerSecond: 30, quality: .high))
        #expect(state { $0.thermalState = .serious } == .running(framesPerSecond: 15, quality: .low))
        // batterySaver off ignores battery and Low Power Mode, never the thermal rows.
        #expect(state { $0.batterySaver = false; $0.onBattery = true; $0.lowPowerMode = true } == .running(framesPerSecond: 30, quality: .high))
        #expect(state { $0.batterySaver = false; $0.thermalState = .serious } == .running(framesPerSecond: 15, quality: .low))
        #expect(state { $0.batterySaver = false; $0.thermalState = .critical } == .paused(.thermalCritical))
    }
}
