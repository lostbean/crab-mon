import Foundation

/// Claude internal: `plan-usage-history.json` in a Desktop data dir (docs/probe-findings.md).
/// Desktop appends a sample of its own usage figures about every 5 to 15 minutes, but only for some
/// time after its menu bar icon was last opened. Samples carry an organization and no reset times.
public enum DesktopUsageHistory {
  /// Desktop's slowest write interval plus a minute: a younger sample is as current as it gets.
  public static let freshFor: TimeInterval = 16 * 60
  static let fiveHours: TimeInterval = 5 * 3600
  static let week: TimeInterval = 7 * 86400

  private struct File: Decodable {
    struct Sample: Decodable {
      let t: Double
      let org: String?
      let u: [String: Double]
    }
    let version: Int
    let samples: [Sample]
  }

  /// The newest sample of `organization`. Without a known organization, a file that holds more than
  /// one gives nothing: its last sample may be from another login. A figure older than its own
  /// window is left out, since that window has reset since.
  public static func latest(_ data: Data, organization: String?, now: Date) -> UsageReading? {
    guard let file = try? JSONDecoder().decode(File.self, from: data), file.version == 2 else { return nil }
    if organization == nil, Set(file.samples.map(\.org)).count > 1 { return nil }
    let candidates = file.samples.filter {
      (organization == nil || $0.org == organization) && $0.t / 1000 <= now.timeIntervalSince1970 + 60
    }
    guard let sample = candidates.max(by: { $0.t < $1.t }) else { return nil }
    let at = Date(timeIntervalSince1970: sample.t / 1000)
    let age = now.timeIntervalSince(at)
    func window(_ key: String, _ length: TimeInterval) -> UsageReading.Window? {
      guard age < length, let percent = sample.u[key] else { return nil }
      return UsageReading.Window(percent: percent, resetsAt: nil)
    }
    let reading = UsageReading(
      fiveHour: window("fh", fiveHours), weekly: window("sd", week), weeklyOpus: window("so", week),
      weeklySonnet: window("sn", week), fetchedAt: at, missingFields: [], unknownFields: [])
    return reading.fiveHour == nil && reading.weekly == nil ? nil : reading
  }
}
