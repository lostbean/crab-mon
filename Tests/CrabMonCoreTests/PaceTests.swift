import Foundation
import Testing

@testable import CrabMonCore

@Suite struct PaceTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func weeklyOnPaceWhenTheAverageRateResetsFirst() {
    // 2 days in, 26% used: 13%/day ends the week at 91%.
    let window = UsageReading.Window(percent: 26, resetsAt: now.addingTimeInterval(5 * 86400))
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

  @Test func weeklyUnusedWhenMuchIsLeftAtTheReset() {
    // 4 days in, 32% used: 8%/day ends the week at 56%.
    let window = UsageReading.Window(percent: 32, resetsAt: now.addingTimeInterval(3 * 86400))
    #expect(Pace.weekly(window, now: now) == .unused(44))
    let idle = UsageReading.Window(percent: 0, resetsAt: now.addingTimeInterval(3 * 86400))
    #expect(Pace.weekly(idle, now: now) == .unused(100))
  }

  @Test func weeklyWaitsForEnoughOfTheWeek() {
    func pace(_ percent: Double, daysIn: Double) -> Pace {
      Pace.weekly(.init(percent: percent, resetsAt: now.addingTimeInterval((7 - daysIn) * 86400)), now: now)
    }
    #expect(pace(10, daysIn: 0.5) == .unknown)
    guard case .limitAt = pace(30, daysIn: 0.5) else {
      Issue.record("expected a limit")
      return
    }
    #expect(pace(5, daysIn: 1.5) == .onPace)
    #expect(pace(50, daysIn: 7.5) == .unknown)
  }

  @Test func underFivePercentToSpareIsTight() {
    func pace(_ percent: Double) -> Pace {
      Pace.weekly(.init(percent: percent, resetsAt: now.addingTimeInterval(3.5 * 86400)), now: now)
    }
    // Halfway through the week, so it ends at twice the percentage.
    #expect(pace(47) == .onPace)
    #expect(pace(47.5) == .onPace)
    guard case .tight(let left) = pace(48) else {
      Issue.record("expected a tight finish")
      return
    }
    #expect(abs(left - 4) < 0.001)
    guard case .limitAt = pace(51) else {
      Issue.record("expected a limit")
      return
    }
  }

  private func outlook(
    fiveHour: Double? = nil, weekly: Double, resetsInDays days: Double, samples: [Pace.Sample] = []
  ) -> Pace.Outlook {
    let reading = UsageReading(
      fiveHour: fiveHour.map { .init(percent: $0, resetsAt: now.addingTimeInterval(3600)) },
      weekly: .init(percent: weekly, resetsAt: now.addingTimeInterval(days * 86400)),
      weeklyOpus: nil, weeklySonnet: nil, fetchedAt: now, missingFields: [], unknownFields: [])
    return Pace.Outlook(reading, samples: samples, now: now)
  }

  @Test func aFindingIsSoonInTheLastDay() {
    // Much unused: soon only once the reset is under 24 hours away.
    #expect(outlook(weekly: 20, resetsInDays: 1.1).finding?.soon == false)
    let unused = outlook(weekly: 20, resetsInDays: 0.9).finding
    #expect(unused?.soon == true && unused?.runningOut == false)
    // 2 days in, 60%: the limit is 1.33 days away; at 80% it is half a day away.
    #expect(outlook(weekly: 60, resetsInDays: 5).finding?.soon == false)
    let limit = outlook(weekly: 80, resetsInDays: 5).finding
    #expect(limit?.soon == true && limit?.runningOut == true)
    // A tight finish in the last day.
    let tight = outlook(weekly: 84, resetsInDays: 0.9).finding
    #expect(tight?.soon == true && tight?.runningOut == true)
    #expect(outlook(weekly: 75, resetsInDays: 0.9).finding == nil)
  }

  @Test func theMostPressingFindingWins() {
    // The 5-hour limit is reached, and the week would go unused.
    #expect(outlook(fiveHour: 100, weekly: 10, resetsInDays: 3).finding?.window == .fiveHour)
    // A tight 5 hours is soon; a weekly limit days away is not.
    let samples = [
      Pace.Sample(at: now.addingTimeInterval(-1800), percent: 69), .init(at: now, percent: 78),
    ]
    let both = outlook(fiveHour: 78, weekly: 60, resetsInDays: 5, samples: samples)
    #expect(both.finding?.window == .fiveHour)
    guard case .tight = both.fiveHour, case .limitAt = both.weekly else {
      Issue.record("expected a tight 5 hours and a weekly limit")
      return
    }
    // A weekly limit within the day goes before a tight 5 hours.
    let week = outlook(fiveHour: 78, weekly: 80, resetsInDays: 5, samples: samples)
    #expect(week.finding?.window == .week)
  }

  @Test func theForecastIsWhereTheWeekEnds() {
    #expect(outlook(weekly: 32, resetsInDays: 3).weekEnd == 56)
    #expect(outlook(weekly: 60, resetsInDays: 5).weekEnd == 210)
    #expect(outlook(weekly: 10, resetsInDays: 6.5).weekEnd == nil)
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
