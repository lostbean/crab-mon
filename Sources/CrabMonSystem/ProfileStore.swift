import CrabMonCore
import Foundation

/// crab-mon's profiles file (brief §4, crab-mon's own files): versioned JSON, written atomically
/// under crab-mon's own folder. W5 folds it into the settings file.
public struct ProfileFile: Codable, Equatable, Sendable {
  public static let currentVersion = 1

  public var version: Int
  public var profiles: [Profile]
  /// User labels for accounts, by account ID. Raw IDs and emails are never shown.
  public var accountLabels: [String: String]
  /// Keys of acknowledged warnings; a warning re-raises when its key changes.
  public var acknowledgedWarnings: [String]
  /// Account IDs whose usage polling the user turned on; shared by that account's profiles.
  public var usagePolling: [String]

  public init(
    profiles: [Profile] = [], accountLabels: [String: String] = [:], acknowledgedWarnings: [String] = [],
    usagePolling: [String] = []
  ) {
    version = Self.currentVersion
    self.profiles = profiles
    self.accountLabels = accountLabels
    self.acknowledgedWarnings = acknowledgedWarnings
    self.usagePolling = usagePolling
  }

  public func label(for id: AccountID) -> String {
    if let label = accountLabels[id.raw] { return label }
    return "account …" + id.raw.suffix(4)
  }
}

public struct ProfileStore: Sendable {
  public enum LoadResult: Equatable, Sendable {
    case firstRun
    case loaded(ProfileFile)
    /// The file exists but is unreadable or from a newer crab-mon: it is left untouched.
    case unusable(String)
  }

  public let url: URL

  public init(directory: URL = Self.defaultDirectory) {
    url = directory.appendingPathComponent("profiles.json")
  }

  public static var defaultDirectory: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("crab-mon", isDirectory: true)
  }

  public func load() -> LoadResult {
    guard let data = try? Data(contentsOf: url) else { return .firstRun }
    guard let file = try? JSONDecoder().decode(ProfileFile.self, from: data) else {
      return .unusable("profiles.json could not be read")
    }
    guard file.version <= ProfileFile.currentVersion else {
      return .unusable("profiles.json is from a newer crab-mon (version \(file.version))")
    }
    return .loaded(file)
  }

  public func save(_ file: ProfileFile) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(file).write(to: url, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}
