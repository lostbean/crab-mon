import Testing

@testable import CrabMonCore

@Suite struct PollCadenceTests {
  @Test func activeIsFiveMinutesAndIdleFollowsTheSetting() {
    #expect(PollCadence.interval(isActive: true, idleMinutes: 30, backoffSteps: 0) == 300)
    #expect(PollCadence.interval(isActive: false, idleMinutes: 30, backoffSteps: 0) == 1800)
    #expect(PollCadence.interval(isActive: false, idleMinutes: 1, backoffSteps: 0) == 300)
    #expect(PollCadence.interval(isActive: false, idleMinutes: 600, backoffSteps: 0) == 3600)
  }

  @Test func backoffDoublesUpToAnHour() {
    #expect(PollCadence.interval(isActive: true, idleMinutes: 30, backoffSteps: 1) == 600)
    #expect(PollCadence.interval(isActive: true, idleMinutes: 30, backoffSteps: 20) == 3600)
    #expect(PollCadence.interval(isActive: false, idleMinutes: 60, backoffSteps: 3) == 3600)
  }

  @Test func jitterStaysWithinAMinute() {
    #expect(PollCadence.jitter(0.5) == 30)
    #expect(PollCadence.jitter(7) == 60)
  }
}

@Suite struct SourceLogTests {
  @Test func keepsTransitionsOnlyAndTheLastTwenty() {
    var log = SourceLog()
    log.record("usage", "ok")
    log.record("usage", "ok")
    #expect(log.entries["usage"]?.count == 1)
    for i in 0..<30 { log.record("usage", "s\(i)") }
    #expect(log.entries["usage"]?.count == 20)
    #expect(log.current("usage") == "s29")
  }
}
