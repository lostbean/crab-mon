import Foundation
import Testing

@testable import CrabMonCore

@Suite struct RateLimitHoldTests {
  let now = Date(timeIntervalSince1970: 1_000_000)

  @Test func countsDownToZero() {
    let hold = RateLimitHold(until: now + 600, steps: 1)
    #expect(hold.remaining(at: now) == 600)
    #expect(hold.remaining(at: now + 599) == 1)
    #expect(hold.remaining(at: now + 600) == 0)
    #expect(hold.remaining(at: now + 9000) == 0)
  }

  @Test func theLongestBackoffIsHonoredButAClockSetBackIsNot() {
    let hold = RateLimitHold(until: now + PollCadence.maxBackoff, steps: 4)
    #expect(hold.remaining(at: now) == PollCadence.maxBackoff)
    #expect(hold.remaining(at: now - 86400) == 0)
  }
}
