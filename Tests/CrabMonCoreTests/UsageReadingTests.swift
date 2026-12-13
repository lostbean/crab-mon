import Foundation
import Testing

@testable import CrabMonCore

@Suite struct UsageReadingTests {
  let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func decodesKnownWindows() throws {
    let json = #"""
      {"five_hour":{"utilization":12.5,"resets_at":"2026-12-13T20:00:00.123456+00:00"},
       "seven_day":{"utilization":41,"resets_at":"2026-12-17T09:00:00+00:00"},
       "seven_day_opus":null}
      """#
    let reading = try UsageReading.decode(Data(json.utf8), fetchedAt: fetchedAt).get()
    #expect(reading.fiveHour?.percent == 12.5)
    #expect(reading.weekly?.percent == 41)
    #expect(reading.weekly?.resetsAt == ISO8601DateFormatter().date(from: "2026-12-17T09:00:00Z"))
    #expect(reading.fiveHour?.resetsAt != nil)
    #expect(reading.weeklyOpus == nil)
    #expect(reading.fetchedAt == fetchedAt)
  }

  @Test func missingWindowHidesOnlyThatFigure() throws {
    let json = #"{"seven_day":{"utilization":5,"resets_at":null}}"#
    let reading = try UsageReading.decode(Data(json.utf8), fetchedAt: fetchedAt).get()
    #expect(reading.fiveHour == nil)
    #expect(reading.weekly?.percent == 5)
    #expect(reading.weekly?.resetsAt == nil)
    #expect(reading.missingFields.contains("five_hour"))
  }

  @Test func unknownWindowsAreRecordedNotFatal() throws {
    let json = #"{"seven_day":{"utilization":5},"seven_day_new_thing":{"utilization":1}}"#
    let reading = try UsageReading.decode(Data(json.utf8), fetchedAt: fetchedAt).get()
    #expect(reading.unknownFields == ["seven_day_new_thing"])
  }

  @Test func noKnownWindowIsAContractChange() {
    #expect(throws: UsageReading.DecodeIssue.noKnownWindow) {
      try UsageReading.decode(Data(#"{"something":1}"#.utf8), fetchedAt: fetchedAt).get()
    }
    #expect(throws: UsageReading.DecodeIssue.notJSON) {
      try UsageReading.decode(Data("<html>".utf8), fetchedAt: fetchedAt).get()
    }
  }
}
