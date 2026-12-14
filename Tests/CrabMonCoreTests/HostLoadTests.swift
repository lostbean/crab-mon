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
