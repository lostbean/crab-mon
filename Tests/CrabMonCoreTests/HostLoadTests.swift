import Foundation
import Testing

@testable import CrabMonCore

@Suite struct HostLoadTests {
  @Test func cpuPercentIsBusyTicksOverTotalSinceLastSample() {
    let previous = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
    let current = CPUTicks(user: 160, system: 70, idle: 1020, nice: 0)
    // busy delta 80, total delta 250
    #expect(CPUTicks.percentBusy(from: previous, to: current) == 32)
  }

  @Test func cpuPercentWithNoElapsedTicksIsZero() {
    let ticks = CPUTicks(user: 1, system: 1, idle: 1, nice: 0)
    #expect(CPUTicks.percentBusy(from: ticks, to: ticks) == 0)
  }

  @Test func memoryUsedCountsActiveWiredAndCompressed() {
    let pages = MemoryPages(active: 100, inactive: 50, wired: 30, compressed: 20, free: 300, pageSize: 16384)
    #expect(pages.percentUsed(totalBytes: 500 * 16384) == 30)
  }
}

@Suite struct CPUMeterTests {
  func ticks(busy: UInt64, idle: UInt64) -> CPUTicks { CPUTicks(user: busy, system: 0, idle: idle, nice: 0) }

  @Test func samplesTakenTooCloseKeepTheBaselineAndTheLastReading() {
    var meter = CPUMeter(minimumInterval: 1)
    let t0 = Date()
    #expect(meter.update(ticks(busy: 0, idle: 0), at: t0) == nil)
    #expect(meter.update(ticks(busy: 60, idle: 40), at: t0.addingTimeInterval(2)) == 60)
    // A view redraw right after asks again: same ticks, a few ms later. The reading holds.
    #expect(meter.update(ticks(busy: 60, idle: 40), at: t0.addingTimeInterval(2.01)) == 60)
    #expect(meter.update(ticks(busy: 90, idle: 50), at: t0.addingTimeInterval(4)) == 75)
  }
}
