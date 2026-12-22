import CrabMonCore
import Foundation
import Testing

@testable import CrabMonSystem

@Suite struct RateLimitStoreTests {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let now = Date(timeIntervalSince1970: 1_000_000)

  @Test func aRunningWaitSurvivesARestartAndAFinishedOneDoesNot() {
    defer { try? FileManager.default.removeItem(at: directory) }
    let running = RateLimitHold(until: now + 1200, steps: 2)
    RateLimitStore(directory: directory).write([
      "running": running, "over": RateLimitHold(until: now - 1, steps: 1),
    ])
    #expect(RateLimitStore(directory: directory).read(now: now) == ["running": running])
  }

  @Test func aMissingOrBrokenFileMeansNoWait() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = RateLimitStore(directory: directory)
    #expect(store.read(now: now).isEmpty)
    store.write([:])
    try Data("{".utf8).write(to: store.url)
    #expect(store.read(now: now).isEmpty)
  }
}
