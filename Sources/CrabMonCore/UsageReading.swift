import Foundation

/// One reading of an account's usage windows from the usage endpoint (brief §4, Claude internals).
/// Decoding is tolerant: a missing window hides only that figure, unknown windows are recorded.
public struct UsageReading: Equatable, Sendable {
  public struct Window: Equatable, Sendable {
    /// Percent of the window's limit used, 0–100 (can exceed 100 with overage).
    public let percent: Double
    public let resetsAt: Date?

    public init(percent: Double, resetsAt: Date?) {
      self.percent = percent
      self.resetsAt = resetsAt
    }
  }

  public let fiveHour: Window?
  public let weekly: Window?
  public let weeklyOpus: Window?
  public let weeklySonnet: Window?
  public let fetchedAt: Date
  public let missingFields: [String]
  public let unknownFields: [String]

  public enum DecodeIssue: Error, Equatable, Sendable {
    case notJSON
    case noKnownWindow
  }

  static let knownKeys = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"]

  public static func decode(_ data: Data, fetchedAt: Date) -> Result<UsageReading, DecodeIssue> {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return .failure(.notJSON)
    }
    func window(_ key: String) -> Window? {
      guard let dict = object[key] as? [String: Any],
        let percent = (dict["utilization"] as? NSNumber)?.doubleValue
      else { return nil }
      return Window(percent: percent, resetsAt: (dict["resets_at"] as? String).flatMap(parseDate))
    }
    let reading = UsageReading(
      fiveHour: window("five_hour"), weekly: window("seven_day"), weeklyOpus: window("seven_day_opus"),
      weeklySonnet: window("seven_day_sonnet"), fetchedAt: fetchedAt,
      missingFields: ["five_hour", "seven_day"].filter { window($0) == nil },
      unknownFields: object.keys.filter { key in
        !knownKeys.contains(key) && (object[key] as? [String: Any])?["utilization"] != nil
      }.sorted())
    guard reading.fiveHour != nil || reading.weekly != nil else { return .failure(.noKnownWindow) }
    return .success(reading)
  }

  /// This reading with reset times it lacks taken from `previous`, while they are still ahead of it:
  /// Desktop's saved figures carry none.
  public func fillingResets(from previous: UsageReading?) -> UsageReading {
    func fill(_ window: Window?, _ old: Window?) -> Window? {
      guard let window, window.resetsAt == nil, let resets = old?.resetsAt, resets > fetchedAt else {
        return window
      }
      return Window(percent: window.percent, resetsAt: resets)
    }
    return UsageReading(
      fiveHour: fill(fiveHour, previous?.fiveHour), weekly: fill(weekly, previous?.weekly),
      weeklyOpus: fill(weeklyOpus, previous?.weeklyOpus),
      weeklySonnet: fill(weeklySonnet, previous?.weeklySonnet), fetchedAt: fetchedAt,
      missingFields: missingFields, unknownFields: unknownFields)
  }

  private static func parseDate(_ text: String) -> Date? {
    let withFraction = ISO8601DateFormatter()
    withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
  }
}
