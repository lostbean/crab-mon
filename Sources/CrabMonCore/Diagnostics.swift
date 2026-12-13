import CryptoKit
import Foundation

/// Redaction for Diagnostics and "Copy diagnostics" (brief §4, Secrets): `$HOME` becomes `~`,
/// account IDs become short hashes, and no token, email or raw config text is ever included.
public enum Redact {
  public static func path(_ path: String, home: String) -> String {
    guard !home.isEmpty else { return path }
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
  }

  public static func account(_ id: AccountID) -> String {
    "acct:" + SHA256.hash(data: Data(id.raw.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
  }
}

/// Everything the Diagnostics report shows (brief §5, Diagnostics), as plain values.
public struct DiagnosticsInput: Sendable {
  public struct ProfileLine: Sendable {
    public let name: String
    public let configDirStrings: [String]
    public let codePath: String?
    public let keychainItem: String?
    public let keychainModified: Date?
    public let desktopDir: String?
    public let expected: AccountID?
    public let codeAccount: AccountID?
    public let desktopAccount: AccountID?
    public let codeStatus: String?
    public let desktopStatus: String?
    public let loginKind: String
    public let hotkey: String?

    public init(
      name: String, configDirStrings: [String], codePath: String?, keychainItem: String?,
      keychainModified: Date?,
      desktopDir: String?, expected: AccountID?, codeAccount: AccountID?, desktopAccount: AccountID?,
      codeStatus: String?, desktopStatus: String?, loginKind: String, hotkey: String?
    ) {
      self.name = name
      self.configDirStrings = configDirStrings
      self.codePath = codePath
      self.keychainItem = keychainItem
      self.keychainModified = keychainModified
      self.desktopDir = desktopDir
      self.expected = expected
      self.codeAccount = codeAccount
      self.desktopAccount = desktopAccount
      self.codeStatus = codeStatus
      self.desktopStatus = desktopStatus
      self.loginKind = loginKind
      self.hotkey = hotkey
    }
  }

  public struct SessionLine: Sendable {
    public let pid: Int32
    public let profile: String?
    public let embedded: Bool
    public let cwd: String?
    public let status: String?
    public let version: String?

    public init(pid: Int32, profile: String?, embedded: Bool, cwd: String?, status: String?, version: String?)
    {
      self.pid = pid
      self.profile = profile
      self.embedded = embedded
      self.cwd = cwd
      self.status = status
      self.version = version
    }
  }

  public var generatedAt = Date()
  public var home = ""
  public var versions: [(String, String)] = []
  public var safeMode = false
  public var sources = SourceLog()
  public var profiles: [ProfileLine] = []
  public var sessions: [SessionLine] = []
  public var unmapped: [String: Int] = [:]
  public var orphanItems: [(String, Date?)] = []
  /// One line per watched checkout or refused folder; paths are redacted when printed.
  public var checkouts: [String] = []
  public var defaultAccountHistory: [(Date, AccountID?)] = []
  public var liveChildren: [Int32] = []
  public var own: [(String, String)] = []

  public init() {}
}

public enum DiagnosticsReport {
  public static func text(_ input: DiagnosticsInput) -> String {
    let home = input.home
    func path(_ value: String?) -> String { value.map { Redact.path($0, home: home) } ?? "–" }
    func account(_ id: AccountID?) -> String { id.map(Redact.account) ?? "none" }
    func date(_ value: Date?) -> String {
      guard let value else { return "–" }
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime]
      return formatter.string(from: value)
    }

    var lines: [String] = ["crab-mon diagnostics, \(date(input.generatedAt))"]
    if input.safeMode { lines.append("SAFE MODE: started after repeated crashes; sources are off.") }

    lines.append("\n## Versions")
    for (name, value) in input.versions { lines.append("\(name): \(Redact.path(value, home: home))") }

    lines.append("\n## Sources (last \(SourceLog.keep) changes)")
    for source in input.sources.entries.keys.sorted() {
      let entries = input.sources.entries[source] ?? []
      lines.append("\(source): \(entries.last?.state ?? "–")")
      for entry in entries.reversed().dropFirst() { lines.append("    \(date(entry.at)) \(entry.state)") }
    }

    lines.append("\n## Profiles")
    if input.profiles.isEmpty { lines.append("none") }
    for profile in input.profiles {
      lines.append("\(profile.name): expected \(account(profile.expected)), login \(profile.loginKind)")
      if let code = profile.codePath {
        lines.append("  Code: \(path(code)), CLAUDE_CONFIG_DIR \(profile.configDirStrings.map { path($0) })")
        lines.append(
          "    Keychain \(profile.keychainItem ?? "–") modified \(date(profile.keychainModified)),"
            + " on \(account(profile.codeAccount)), \(profile.codeStatus ?? "–")")
      }
      if let desktop = profile.desktopDir {
        lines.append(
          "  Desktop: \(path(desktop)), on \(account(profile.desktopAccount)), \(profile.desktopStatus ?? "–")"
        )
      }
      if let hotkey = profile.hotkey { lines.append("  Hotkey: \(hotkey)") }
    }

    lines.append("\n## Sessions")
    if input.sessions.isEmpty { lines.append("none") }
    for session in input.sessions {
      lines.append(
        "pid \(session.pid): \(session.profile ?? "no profile"), \(session.embedded ? "in Desktop" : "CLI"),"
          + " \(session.status ?? "–"), \(session.version ?? "–"), \(path(session.cwd))")
    }
    let unmapped = input.unmapped.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
    lines.append("Unmapped Claude processes: \(unmapped.isEmpty ? "none" : unmapped.joined(separator: ", "))")

    lines.append("\n## Watched checkouts")
    if input.checkouts.isEmpty { lines.append("none") }
    for line in input.checkouts { lines.append(Redact.path(line, home: home)) }

    lines.append("\n## Default state file account history")
    if input.defaultAccountHistory.isEmpty { lines.append("none recorded") }
    for (at, id) in input.defaultAccountHistory { lines.append("\(date(at)) \(account(id))") }

    lines.append("\n## Orphan Keychain items")
    if input.orphanItems.isEmpty { lines.append("none") }
    for (name, modified) in input.orphanItems { lines.append("\(name) modified \(date(modified))") }

    lines.append("\n## crab-mon")
    lines.append(
      "Live child processes: \(input.liveChildren.isEmpty ? "none" : input.liveChildren.map(String.init).joined(separator: ", "))"
    )
    for (name, value) in input.own { lines.append("\(name): \(value)") }
    return lines.joined(separator: "\n")
  }
}
