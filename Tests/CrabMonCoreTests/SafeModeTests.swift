import Foundation
import Testing

@testable import CrabMonCore

@Suite struct SafeModeTests {
  let t = Date(timeIntervalSince1970: 0)

  @Test func twoShortUncleanLaunchesTrip() {
    #expect(SafeMode.shouldEnter([.init(start: t), .init(start: t)]))
    #expect(!SafeMode.shouldEnter([.init(start: t)]))
  }

  @Test func aSurvivedOrCleanLaunchResets() {
    #expect(!SafeMode.shouldEnter([.init(start: t), .init(start: t, survived: true)]))
    #expect(!SafeMode.shouldEnter([.init(start: t), .init(start: t, cleanExit: true)]))
    #expect(SafeMode.shouldEnter([.init(start: t, survived: true), .init(start: t), .init(start: t)]))
  }

  @Test func historyKeepsTen() {
    var history: [LaunchRecord] = []
    for _ in 0..<15 { history = SafeMode.appending(.init(start: t), to: history) }
    #expect(history.count == 10)
  }
}
