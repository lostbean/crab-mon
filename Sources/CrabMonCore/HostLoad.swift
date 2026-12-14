/// Cumulative CPU ticks across all cores (brief §5, Mac load).
public struct CPUTicks: Equatable, Sendable {
  public let user: UInt64
  public let system: UInt64
  public let idle: UInt64
  public let nice: UInt64

  public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
    self.user = user
    self.system = system
    self.idle = idle
    self.nice = nice
  }

  /// Whole-machine busy percent between two samples.
  public static func percentBusy(from previous: CPUTicks, to current: CPUTicks) -> Double {
    let busy =
      (current.user &- previous.user) &+ (current.system &- previous.system)
      &+ (current.nice &- previous.nice)
    let total = busy &+ (current.idle &- previous.idle)
    guard total > 0 else { return 0 }
    return Double(busy) / Double(total) * 100
  }
}

/// VM page counts (brief §5, Mac load). "Used" is active + wired + compressed, as Activity Monitor
/// approximates memory used.
public struct MemoryPages: Equatable, Sendable {
  public let active: UInt64
  public let inactive: UInt64
  public let wired: UInt64
  public let compressed: UInt64
  public let free: UInt64
  public let pageSize: UInt64

  public init(
    active: UInt64, inactive: UInt64, wired: UInt64, compressed: UInt64, free: UInt64, pageSize: UInt64
  ) {
    self.active = active
    self.inactive = inactive
    self.wired = wired
    self.compressed = compressed
    self.free = free
    self.pageSize = pageSize
  }

  public func percentUsed(totalBytes: UInt64) -> Double {
    guard totalBytes > 0 else { return 0 }
    return Double((active + wired + compressed) * pageSize) / Double(totalBytes) * 100
  }
}
