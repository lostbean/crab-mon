import Foundation

/// When an account will hit a window's limit at its current pace (brief §5, Usage, Time-to-limit):
/// the 5-hour window from a fit over the last 60 min of readings, the weekly window from this
/// week's average rate.
public enum Pace: Equatable, Sendable {
  /// The limit is reached before the window resets, at this time.
  case limitAt(Date)
  /// At this pace the window resets first.
  case onPace
  /// Not enough data to say.
  case unknown

  public struct Sample: Equatable, Sendable {
    public let at: Date
    public let percent: Double
    public init(at: Date, percent: Double) {
      self.at = at
      self.percent = percent
    }
  }

  static let week: TimeInterval = 7 * 24 * 3600

  /// Weekly: the average rate since the window started (resetsAt − 7 days).
  public static func weekly(_ window: UsageReading.Window, now: Date) -> Pace {
    guard let resets = window.resetsAt else { return .unknown }
    if window.percent >= 100 { return .limitAt(now) }
    let elapsed = now.timeIntervalSince(resets.addingTimeInterval(-week))
    guard elapsed > 3600, window.percent > 0 else { return .unknown }
    let rate = window.percent / elapsed
    return project(from: window.percent, rate: rate, now: now, resets: resets)
  }

  /// 5-hour: a least-squares fit over the samples of the last 60 min in the current window.
  public static func fiveHour(_ window: UsageReading.Window, samples: [Sample], now: Date) -> Pace {
    guard let resets = window.resetsAt else { return .unknown }
    if window.percent >= 100 { return .limitAt(now) }
    let recent = samples.filter { now.timeIntervalSince($0.at) <= 3600 && $0.at <= now }
    guard recent.count >= 2, let first = recent.first, let last = recent.last,
      last.at.timeIntervalSince(first.at) >= 10 * 60
    else { return .unknown }
    let xs = recent.map { $0.at.timeIntervalSince(first.at) }
    let ys = recent.map(\.percent)
    let n = Double(recent.count)
    let meanX = xs.reduce(0, +) / n
    let meanY = ys.reduce(0, +) / n
    let sxx = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
    guard sxx > 0 else { return .unknown }
    let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
    let rate = sxy / sxx
    // A falling fit means a reset happened inside the samples; nothing to project.
    guard rate > 0 else { return .onPace }
    return project(from: window.percent, rate: rate, now: now, resets: resets)
  }

  static func project(from percent: Double, rate: Double, now: Date, resets: Date) -> Pace {
    let at = now.addingTimeInterval((100 - percent) / rate)
    return at < resets ? .limitAt(at) : .onPace
  }
}
