import Foundation

/// When an account will hit a window's limit at its current pace (brief §5, Usage, Time-to-limit):
/// the 5-hour window from a fit over the last 60 min of readings, the weekly window from this
/// week's average rate.
public enum Pace: Equatable, Sendable {
  /// The limit is reached before the window resets, at this time.
  case limitAt(Date)
  /// The window resets first, but with only this much left, in percent: too close to call safe.
  case tight(Double)
  /// At this pace the week resets with this much of it unused, in percent.
  case unused(Double)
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

  /// At this pace the window runs out before its reset, or comes too close to it.
  public var runsOut: Bool {
    switch self {
    case .limitAt, .tight: true
    case .unused, .onPace, .unknown: false
    }
  }

  static let week: TimeInterval = 7 * 24 * 3600
  static let day: TimeInterval = 24 * 3600
  /// Less than this left over at the reset counts as running out.
  static let margin: Double = 5
  /// More than this left over at the reset counts as much of the week unused.
  static let spare: Double = 25

  /// Both windows' pace, and the one finding that stands for them in the menu bar and dropdown.
  public struct Outlook: Equatable, Sendable {
    public enum Window: Equatable, Sendable { case fiveHour, week }

    public struct Finding: Equatable, Sendable {
      public let window: Window
      /// `limitAt`, `tight` or `unused`.
      public let pace: Pace
      /// The limit or the reset is under 24 hours away, which earns a warning sign.
      public let soon: Bool

      public var runningOut: Bool { pace.runsOut }
    }

    public let fiveHour: Pace
    public let weekly: Pace
    /// The week's percentage at its reset at this pace, over 100 when it runs out first.
    public let weekEnd: Double?
    /// What to tell the user, if anything: what is soon comes first, then a limit before a tight
    /// finish before unused quota, and the 5-hour window before the week.
    public let finding: Finding?

    public init(_ reading: UsageReading, samples: [Sample], now: Date) {
      fiveHour = reading.fiveHour.map { Pace.fiveHour($0, samples: samples, now: now) } ?? .unknown
      weekly = reading.weekly.map { Pace.weekly($0, now: now) } ?? .unknown
      weekEnd = reading.weekly.flatMap { Pace.weekEnd($0, now: now) }
      let findings = [
        Self.find(.fiveHour, fiveHour, resets: reading.fiveHour?.resetsAt, now: now),
        Self.find(.week, weekly, resets: reading.weekly?.resetsAt, now: now),
      ].compactMap { $0 }
      finding = findings.min { Self.rank($0) < Self.rank($1) }
    }

    private static func find(_ window: Window, _ pace: Pace, resets: Date?, now: Date) -> Finding? {
      let end: Date?
      switch pace {
      case .limitAt(let at): end = at
      case .tight, .unused: end = resets
      case .onPace, .unknown: return nil
      }
      return Finding(window: window, pace: pace, soon: end.map { $0.timeIntervalSince(now) < day } ?? false)
    }

    private static func rank(_ finding: Finding) -> Int {
      let kind =
        switch finding.pace {
        case .limitAt: 0
        case .tight: 2
        default: 4
        }
      return (finding.soon ? 0 : 10) + kind + (finding.window == .week ? 1 : 0)
    }
  }

  /// Weekly: the average rate since the window started (resetsAt − 7 days). Unused quota is judged
  /// from the third day.
  public static func weekly(_ window: UsageReading.Window, now: Date) -> Pace {
    guard let resets = window.resetsAt else { return .unknown }
    if window.percent >= 100 { return .limitAt(now) }
    guard let end = weekEnd(window, now: now) else { return .unknown }
    let elapsed = now.timeIntervalSince(resets.addingTimeInterval(-week))
    if 100 - end > spare { return elapsed >= 2 * day ? .unused(100 - end) : .onPace }
    return project(from: window.percent, rate: window.percent / elapsed, now: now, resets: resets)
  }

  /// Where this week's average rate ends the week, in percent. The first day says little, so it
  /// counts only once 20% is used.
  static func weekEnd(_ window: UsageReading.Window, now: Date) -> Double? {
    guard let resets = window.resetsAt else { return nil }
    let elapsed = now.timeIntervalSince(resets.addingTimeInterval(-week))
    guard now < resets, elapsed > 3600, elapsed >= day || window.percent >= 20 else { return nil }
    return window.percent * week / elapsed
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
    let left = 100 - percent - rate * resets.timeIntervalSince(now)
    if left < 0 { return .limitAt(now.addingTimeInterval((100 - percent) / rate)) }
    return left < margin ? .tight(left) : .onPace
  }
}
