import Testing

@testable import CrabMonCore

@Suite struct LoadHistoryTests {
  @Test func startsWithEmptyColumns() {
    let history = LoadHistory()
    #expect(history.columns == Array(repeating: nil, count: 10))
  }

  @Test func eachColumnKeepsThePeakOfItsThirtySeconds() {
    var history = LoadHistory()
    for (second, percent) in [(0.0, 10), (5, 70), (10, 20), (30, 15), (35, 5)] {
      history.add(percent, at: 1000 + second)
    }
    #expect(history.columns.suffix(2) == [70, 15])
    #expect(history.columns.prefix(8).allSatisfy { $0 == nil })
    #expect(history.latest == 5)
  }

  @Test func oldColumnsScrollOffTheLeftAfterFiveMinutes() {
    var history = LoadHistory()
    for step in 0..<12 { history.add(step * 5, at: Double(step) * 30) }
    #expect(history.columns == [10, 15, 20, 25, 30, 35, 40, 45, 50, 55])
  }

  @Test func aGapLeavesEmptyColumns() {
    // Asleep for a minute: the two missed half-minutes show as empty, not as the last value.
    var history = LoadHistory()
    history.add(40, at: 0)
    history.add(60, at: 90)
    #expect(history.columns.suffix(4) == [40, nil, nil, 60])
  }

  @Test func aClockGoingBackStartsOver() {
    var history = LoadHistory()
    history.add(40, at: 600)
    history.add(20, at: 100)
    #expect(history.columns.suffix(2) == [nil, 20])
    #expect(history.columns.compactMap { $0 } == [20])
  }
}
