import CrabMonCore
import Foundation

/// rate-limits.json under crab-mon's folder: the running rate-limit waits, by account ID.
public struct RateLimitStore: Sendable {
  public let url: URL

  public init(directory: URL = SettingsStore.defaultDirectory) {
    url = directory.appendingPathComponent("rate-limits.json")
  }

  /// The waits still running; an unreadable file counts as none.
  public func read(now: Date = Date()) -> [String: RateLimitHold] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: url),
      let holds = try? decoder.decode([String: RateLimitHold].self, from: data)
    else { return [:] }
    return holds.filter { $0.value.remaining(at: now) > 0 }
  }

  public func write(_ holds: [String: RateLimitHold]) {
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(holds) else { return }
    try? data.write(to: url, options: .atomic)
  }
}
