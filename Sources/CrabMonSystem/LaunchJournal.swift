import CrabMonCore
import Foundation

/// launches.json under crab-mon's folder: one record per launch, for safe mode.
public struct LaunchJournal: Sendable {
  public let url: URL

  public init(directory: URL = SettingsStore.defaultDirectory) {
    url = directory.appendingPathComponent("launches.json")
  }

  public func read() -> [LaunchRecord] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: url),
      let records = try? decoder.decode([LaunchRecord].self, from: data)
    else { return [] }
    return records
  }

  /// Records this launch and says whether to start in safe mode.
  public func begin(at now: Date = Date()) -> Bool {
    let history = read()
    write(SafeMode.appending(LaunchRecord(start: now), to: history))
    return SafeMode.shouldEnter(history)
  }

  public func markSurvived() { updateLast { $0.survived = true } }

  public func markCleanExit() { updateLast { $0.cleanExit = true } }

  /// "Start normally" from safe mode: forget the crash streak.
  public func reset() { write([]) }

  private func updateLast(_ change: (inout LaunchRecord) -> Void) {
    var records = read()
    guard !records.isEmpty else { return }
    change(&records[records.count - 1])
    write(records)
  }

  private func write(_ records: [LaunchRecord]) {
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(records) else { return }
    try? data.write(to: url, options: .atomic)
  }
}
