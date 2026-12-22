import Foundation

/// How often an account's usage is fetched (brief §5, Usage, Cadence).
public enum PollCadence {
  /// While the account has a live session or its profile is in front.
  public static let active: TimeInterval = 5 * 60
  public static let idleRange = 5...60
  public static let defaultIdleMinutes = 30
  public static let maxBackoff: TimeInterval = 60 * 60

  /// The wait before the next fetch. Each backoff step (a 429 or transient failure) doubles it,
  /// up to an hour.
  public static func interval(isActive: Bool, idleMinutes: Int, backoffSteps: Int) -> TimeInterval {
    let idle = TimeInterval(min(max(idleMinutes, idleRange.lowerBound), idleRange.upperBound) * 60)
    let base = isActive ? active : idle
    let factor = pow(2, Double(min(max(backoffSteps, 0), 8)))
    return min(base * factor, max(maxBackoff, base))
  }

  /// When a reading counts as stale: one normal poll plus the age a Desktop sample may already have
  /// when it is read, so an account polling normally never looks stale between polls.
  public static func staleAfter(isActive: Bool, idleMinutes: Int) -> TimeInterval {
    interval(isActive: isActive, idleMinutes: idleMinutes, backoffSteps: 0) + DesktopUsageHistory.freshFor
  }

  /// After wake or when the network returns, polls spread over 0–60 s so accounts don't fire at once.
  public static func jitter(_ unit: Double) -> TimeInterval { min(max(unit, 0), 1) * 60 }
}
