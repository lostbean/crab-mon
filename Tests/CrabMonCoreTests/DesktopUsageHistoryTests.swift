import Foundation
import Testing

@testable import CrabMonCore

@Suite struct DesktopUsageHistoryTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func file(_ samples: [(minutesAgo: Double, org: String, u: String)], version: Int = 2) -> Data {
    let list = samples.map {
      #"{"t":\#(Int((now.timeIntervalSince1970 - $0.minutesAgo * 60) * 1000)),"org":"\#($0.org)","u":\#($0.u)}"#
    }
    return Data(#"{"version":\#(version),"samples":[\#(list.joined(separator: ","))]}"#.utf8)
  }

  @Test func newestSampleOfTheOrganizationWins() {
    let data = file([
      (20, "a", #"{"fh":1,"sd":10}"#), (10, "a", #"{"fh":5,"sd":12,"xu":0}"#), (2, "b", #"{"sd":90}"#),
    ])
    let reading = DesktopUsageHistory.latest(data, organization: "a", now: now)
    #expect(reading?.fiveHour?.percent == 5)
    #expect(reading?.weekly?.percent == 12)
    #expect(reading?.fetchedAt == now.addingTimeInterval(-600))
    #expect(DesktopUsageHistory.latest(data, organization: "c", now: now) == nil)
  }

  @Test func unknownOrganizationNeedsAFileWithOnlyOne() {
    let one = file([(1, "a", #"{"sd":10}"#)])
    let two = file([(9, "a", #"{"sd":10}"#), (1, "b", #"{"sd":20}"#)])
    #expect(DesktopUsageHistory.latest(one, organization: nil, now: now)?.weekly?.percent == 10)
    #expect(DesktopUsageHistory.latest(two, organization: nil, now: now) == nil)
  }

  @Test func figuresOlderThanTheirWindowAreDropped() {
    let sixHours = file([(360, "a", #"{"fh":50,"sd":10}"#)])
    let reading = DesktopUsageHistory.latest(sixHours, organization: "a", now: now)
    #expect(reading?.fiveHour == nil)
    #expect(reading?.weekly?.percent == 10)
    let eightDays = file([(8 * 1440, "a", #"{"fh":50,"sd":10}"#)])
    #expect(DesktopUsageHistory.latest(eightDays, organization: "a", now: now) == nil)
  }

  @Test func otherFormatsGiveNothing() {
    #expect(DesktopUsageHistory.latest(Data("{".utf8), organization: nil, now: now) == nil)
    let next = file([(1, "a", #"{"sd":10}"#)], version: 3)
    #expect(DesktopUsageHistory.latest(next, organization: "a", now: now) == nil)
  }

  @Test func resetTimesCarryOverOnlyWhileAhead() {
    func reading(_ resets: Date?, at: Date) -> UsageReading {
      UsageReading(
        fiveHour: nil, weekly: .init(percent: 5, resetsAt: resets), weeklyOpus: nil, weeklySonnet: nil,
        fetchedAt: at, missingFields: [], unknownFields: [])
    }
    let ahead = now.addingTimeInterval(60)
    let fresh = reading(nil, at: now)
    #expect(fresh.fillingResets(from: reading(ahead, at: now - 600)).weekly?.resetsAt == ahead)
    #expect(fresh.fillingResets(from: reading(now - 60, at: now - 600)).weekly?.resetsAt == nil)
  }

  @Test func organizationIsReadOnlyForTheAccount() {
    let state = Data(#"{"oauthAccount":{"accountUuid":"u1","organizationUuid":"o1"}}"#.utf8)
    #expect(AccountScan.codeOrganization(state, of: AccountID("u1")) == "o1")
    #expect(AccountScan.codeOrganization(state, of: AccountID("u2")) == nil)
  }

  @Test func aNormallyPolledAccountIsNeverStale() {
    for active in [true, false] {
      let wait = PollCadence.interval(isActive: active, idleMinutes: 30, backoffSteps: 0)
      #expect(PollCadence.staleAfter(isActive: active, idleMinutes: 30) > wait + 15 * 60)
    }
  }
}
