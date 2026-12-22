import CrabMonCore
import Foundation

/// crab-mon's settings file (brief §5, Reliability): versioned JSON under crab-mon's own folder,
/// written atomically with 0600. Version 1 was profiles.json (W3–W4); version 2 adds the settings;
/// version 3 adds watched folders, the git path, the active window and a Work item switch, no
/// longer read since the Work item was dropped; version 4 adds warning notifications and update
/// checks, both off, and later the terminal app, unset: an added field with a default needs no new
/// version.
public struct SettingsFile: Codable, Equatable, Sendable {
  public static let currentVersion = 4

  public var version: Int
  public var profiles: [Profile]
  /// User labels for accounts, by account ID. Raw IDs and emails are never shown.
  public var accountLabels: [String: String]
  /// Keys of acknowledged warnings; a warning re-raises when its key changes.
  public var acknowledgedWarnings: [String]
  /// Account IDs whose usage polling the user turned on; shared by that account's profiles.
  public var usagePolling: [String]
  /// Minutes between fetches for an account with no live session and not in front, 5–60.
  public var idlePollMinutes: Int
  public var showResourcesItem: Bool
  /// Folders scanned for checkouts; none by default (brief §5, Watched checkouts).
  public var watchedFolders: [WatchedFolder]
  /// git to use instead of the one found; nil finds one.
  public var gitPath: String?
  /// "Active" means changed within this many days.
  public var activeDays: Int
  /// Opt-in notifications for open warnings.
  public var notifyWarnings: Bool
  /// Opt-in Sparkle update checks; release builds only (brief §4, Distribution).
  public var checkForUpdates: Bool
  /// The offer made when the notch hides the item was declined; it is not shown again.
  public var notchOfferDismissed: Bool
  /// Bundle ID of the app that opens profile terminals; nil uses the default app for `.command`
  /// files (brief §5, Launch and switch).
  public var terminalApp: String?
  /// Opt-in: when a login has expired, have Claude Code renew it (brief §5, Usage).
  public var renewLogins: Bool

  public init(
    profiles: [Profile] = [], accountLabels: [String: String] = [:], acknowledgedWarnings: [String] = [],
    usagePolling: [String] = [], idlePollMinutes: Int = PollCadence.defaultIdleMinutes,
    showResourcesItem: Bool = true, watchedFolders: [WatchedFolder] = [], gitPath: String? = nil,
    activeDays: Int = Activity.defaultDays,
    notifyWarnings: Bool = false, checkForUpdates: Bool = false, notchOfferDismissed: Bool = false,
    terminalApp: String? = nil, renewLogins: Bool = false
  ) {
    version = Self.currentVersion
    self.profiles = profiles
    self.accountLabels = accountLabels
    self.acknowledgedWarnings = acknowledgedWarnings
    self.usagePolling = usagePolling
    self.idlePollMinutes = idlePollMinutes
    self.showResourcesItem = showResourcesItem
    self.watchedFolders = watchedFolders
    self.gitPath = gitPath
    self.activeDays = activeDays
    self.notifyWarnings = notifyWarnings
    self.checkForUpdates = checkForUpdates
    self.notchOfferDismissed = notchOfferDismissed
    self.terminalApp = terminalApp
    self.renewLogins = renewLogins
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decode(Int.self, forKey: .version)
    profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
    accountLabels = try c.decodeIfPresent([String: String].self, forKey: .accountLabels) ?? [:]
    acknowledgedWarnings = try c.decodeIfPresent([String].self, forKey: .acknowledgedWarnings) ?? []
    usagePolling = try c.decodeIfPresent([String].self, forKey: .usagePolling) ?? []
    idlePollMinutes =
      try c.decodeIfPresent(Int.self, forKey: .idlePollMinutes) ?? PollCadence.defaultIdleMinutes
    showResourcesItem = try c.decodeIfPresent(Bool.self, forKey: .showResourcesItem) ?? true
    watchedFolders = try c.decodeIfPresent([WatchedFolder].self, forKey: .watchedFolders) ?? []
    gitPath = try c.decodeIfPresent(String.self, forKey: .gitPath)
    activeDays = try c.decodeIfPresent(Int.self, forKey: .activeDays) ?? Activity.defaultDays
    notifyWarnings = try c.decodeIfPresent(Bool.self, forKey: .notifyWarnings) ?? false
    checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? false
    notchOfferDismissed = try c.decodeIfPresent(Bool.self, forKey: .notchOfferDismissed) ?? false
    terminalApp = try c.decodeIfPresent(String.self, forKey: .terminalApp)
    renewLogins = try c.decodeIfPresent(Bool.self, forKey: .renewLogins) ?? false
  }

  public enum DecodeIssue: Error, Equatable, Sendable {
    case unreadable
    case newer(Int)
  }

  /// Decodes any known version and brings it to the current one. A newer version is refused.
  public static func decode(_ data: Data) -> Result<SettingsFile, DecodeIssue> {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let version = (object["version"] as? NSNumber)?.intValue
    else { return .failure(.unreadable) }
    guard version <= currentVersion else { return .failure(.newer(version)) }
    guard var file = try? JSONDecoder().decode(SettingsFile.self, from: data) else {
      return .failure(.unreadable)
    }
    // 1 → 2: the settings fields are new; their defaults were filled in while decoding.
    file.version = currentVersion
    return .success(file)
  }

  public func label(for id: AccountID) -> String {
    if let label = accountLabels[id.raw] { return label }
    return "account …" + id.raw.suffix(4)
  }
}

public struct SettingsStore: Sendable {
  public enum LoadResult: Equatable, Sendable {
    case firstRun
    case loaded(SettingsFile)
    /// The file exists but is unreadable or from a newer crab-mon: it is left untouched.
    case unusable(String)
  }

  public let directory: URL
  public var url: URL { directory.appendingPathComponent("settings.json") }
  /// Version 1's file, migrated on first load.
  var legacyURL: URL { directory.appendingPathComponent("profiles.json") }
  var backupDirectory: URL { directory.appendingPathComponent("backups", isDirectory: true) }

  public init(directory: URL = Self.defaultDirectory) {
    self.directory = directory
  }

  public static var defaultDirectory: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("crab-mon", isDirectory: true)
  }

  /// Loads settings.json, or migrates profiles.json into it. Any file whose version is older than
  /// the current one is copied into backups/ before it is rewritten.
  public func load() -> LoadResult {
    let source: URL
    if FileManager.default.fileExists(atPath: url.path) {
      source = url
    } else if FileManager.default.fileExists(atPath: legacyURL.path) {
      source = legacyURL
    } else {
      return .firstRun
    }
    guard let data = try? Data(contentsOf: source) else {
      return .unusable("\(source.lastPathComponent) can't be read")
    }
    switch SettingsFile.decode(data) {
    case .failure(.unreadable): return .unusable("\(source.lastPathComponent) can't be read")
    case .failure(.newer(let version)):
      return .unusable("\(source.lastPathComponent) is from a newer crab-mon (version \(version))")
    case .success(let file):
      let oldVersion = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? Int
      if source == legacyURL || oldVersion != SettingsFile.currentVersion {
        do {
          try backup(data, name: source.lastPathComponent, version: oldVersion ?? 0)
          try save(file)
          if source == legacyURL { try FileManager.default.removeItem(at: legacyURL) }
        } catch {
          return .unusable("settings couldn't be migrated; the old file is untouched")
        }
      }
      return .loaded(file)
    }
  }

  public func save(_ file: SettingsFile) throws {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(file).write(to: url, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  private func backup(_ data: Data, name: String, version: Int) throws {
    try FileManager.default.createDirectory(
      at: backupDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let stamp = Int(Date().timeIntervalSince1970)
    let target = backupDirectory.appendingPathComponent("\(name).v\(version).\(stamp)")
    try data.write(to: target, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
  }
}
