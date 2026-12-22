import Foundation

/// The wait after Anthropic answered 429 for an account. Only a click on Refresh asks sooner; it is
/// kept on disk so a restart doesn't cut it short.
public struct RateLimitHold: Codable, Equatable, Sendable {
  public var until: Date
  /// The backoff steps behind this wait, so the next 429 after a restart still waits longer.
  public var steps: Int

  public init(until: Date, steps: Int) {
    self.until = until
    self.steps = steps
  }

  /// Seconds left; 0 once over. No hold is longer than the longest backoff, so one that claims to be
  /// comes from a clock that was set back, and is over too.
  public func remaining(at now: Date) -> TimeInterval {
    let left = until.timeIntervalSince(now)
    return left > 0 && left <= PollCadence.maxBackoff ? left : 0
  }
}
