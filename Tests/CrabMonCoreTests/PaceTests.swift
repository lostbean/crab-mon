import Foundation
import Testing

@testable import CrabMonCore

@Suite struct PaceTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func weeklyOnPaceWhenTheAverageRateResetsFirst() {
    // 2 days in, 16% used: 8%/day, 100% would take 12.5 days.
    let window = UsageReading.Window(percent: 16, resetsAt: now.addingTimeInterval(5 * 86400))
    #expect(Pace.weekly(window, now: now) == .onPace)
  }

  @Test func weeklyLimitBeforeReset() {
    // 2 days in, 60% used: 30%/day, the rest takes 1.33 days, reset is in 5.
    let window = UsageReading.Window(percent: 60, resetsAt: now.addingTimeInterval(5 * 86400))
    guard case .limitAt(let at) = Pace.weekly(window, now: now) else {
      Issue.record("expected a limit")
      return
    }
    #expect(abs(at.timeIntervalSince(now) - 40.0 / 30 * 86400) < 1)
  }

  @Test func fiveHourFitsTheLastHour() {
    let window = UsageReading.Window(percent: 70, resetsAt: now.addingTimeInterval(3 * 3600))
    // 1% per minute over the last 30 min.
    let samples = stride(from: 30, through: 0, by: -5).map {
      Pace.Sample(at: now.addingTimeInterval(-Double($0) * 60), percent: 70 - Double($0))
    }
    guard case .limitAt(let at) = Pace.fiveHour(window, samples: samples, now: now) else {
      Issue.record("expected a limit")
      return
    }
    #expect(abs(at.timeIntervalSince(now) - 30 * 60) < 1)
  }

  @Test func fiveHourNeedsTenMinutesOfSamplesAndIgnoresOldOnes() {
    let window = UsageReading.Window(percent: 50, resetsAt: now.addingTimeInterval(3600))
    let short = [Pace.Sample(at: now.addingTimeInterval(-300), percent: 40), .init(at: now, percent: 50)]
    #expect(Pace.fiveHour(window, samples: short, now: now) == .unknown)
    let old = [Pace.Sample(at: now.addingTimeInterval(-7200), percent: 0), .init(at: now, percent: 50)]
    #expect(Pace.fiveHour(window, samples: old, now: now) == .unknown)
  }

  @Test func fullWindowIsAtTheLimitNow() {
    let window = UsageReading.Window(percent: 100, resetsAt: now.addingTimeInterval(600))
    #expect(Pace.weekly(window, now: now) == .limitAt(now))
  }
}
