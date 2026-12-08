import Foundation
import Testing
@testable import MausamLiveWallpaper

/// docs/weather-data.md: wind conventions, time selection and request budget tests.
@Suite struct WindMathTests {
    @Test(arguments: [(0.0, 0.0, -10.0), (90.0, -10.0, 0.0), (180.0, 0.0, 10.0), (270.0, 10.0, 0.0)])
    func fromDirectionToComponents(direction: Double, u: Double, v: Double) {
        let c = WindMath.components(speed: 10, fromDirection: direction)
        #expect(abs(c.u - u) < 1e-9 && abs(c.v - v) < 1e-9)
    }
}

@Suite struct FieldTimingTests {
    let times = [0.0, 3600, 7200].map { Date(timeIntervalSince1970: $0) }

    @Test func betweenHoursBlends() {
        #expect(FieldTiming.frame(for: Date(timeIntervalSince1970: 900), times: times)
                == FieldFrame(index0: 0, index1: 1, blend: 0.25, isStale: false))
        #expect(FieldTiming.frame(for: Date(timeIntervalSince1970: 3600), times: times)
                == FieldFrame(index0: 1, index1: 2, blend: 0, isStale: false))
    }

    @Test func beforeFirstHour() {
        #expect(FieldTiming.frame(for: Date(timeIntervalSince1970: -50), times: times)
                == FieldFrame(index0: 0, index1: 0, blend: 0, isStale: false))
    }

    @Test func atOrAfterLastHourIsStale() {
        #expect(FieldTiming.frame(for: Date(timeIntervalSince1970: 7200), times: times)
                == FieldFrame(index0: 2, index1: 2, blend: 0, isStale: true))
        #expect(FieldTiming.frame(for: Date(timeIntervalSince1970: 99_999), times: times)?.isStale == true)
    }

    @Test func emptyIsNil() {
        #expect(FieldTiming.frame(for: Date(), times: []) == nil)
    }
}

@Suite struct RequestBudgetTests {
    @Test func defaultSettingsPass() {
        // Spec example: 486 points x 12 fetches + 12 point fetches = 5,844.
        let plan = RequestBudget.plan(width: 24, aspect: 1.6, spacing: 1, refreshHours: 2, overlay: true)
        #expect(plan == RequestBudget.Plan(refreshHours: 2, spacing: 1, points: 486, callsPerDay: 5_844))
    }

    @Test func wideRegionIsAdjusted() {
        let plan = RequestBudget.plan(width: 40, aspect: 1.6, spacing: 1, refreshHours: 2, overlay: false)
        #expect(plan.refreshHours == 3)   // first the interval...
        #expect(plan.spacing == 1.5)      // ...then the spacing
        #expect(plan.callsPerDay <= RequestBudget.limit)
    }

    @Test func neverExceedsTheLimit() {
        for width in stride(from: 8.0, through: 60, by: 1) {
            for spacing in [0.5, 0.75, 1, 1.5, 2] {
                for refresh in [1.0, 1.5, 2, 3] {
                    for aspect in [1.33, 1.54, 1.6, 2.33] {
                        for overlay in [false, true] {
                            let plan = RequestBudget.plan(width: width, aspect: aspect, spacing: spacing,
                                                          refreshHours: refresh, overlay: overlay)
                            #expect(plan.callsPerDay <= RequestBudget.limit, "W \(width) s \(spacing) r \(refresh) a \(aspect)")
                            #expect(plan.refreshHours >= refresh)  // never more often than configured
                        }
                    }
                }
            }
        }
    }
}
