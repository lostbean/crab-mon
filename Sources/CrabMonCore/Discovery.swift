import Foundation

/// What the scanner saw on the machine; discovery is a pure function of it (brief §5, Profiles).
public struct DiscoverySnapshot: Sendable {
  public struct CodeDir: Sendable {
    public let path: String
    /// The path with symlinks resolved, when different.
    public let resolvedPath: String?
    public let account: AccountObservation
    public init(path: String, resolvedPath: String? = nil, account: AccountObservation) {
      self.path = path
      self.resolvedPath = resolvedPath
      self.account = account
    }
  }

  public struct DesktopDir: Sendable {
    public let path: String
    public let account: AccountObservation
    public init(path: String, account: AccountObservation) {
      self.path = path
      self.account = account
    }
  }

  public struct KeychainItem: Sendable, Equatable {
    public let service: String
    public let modified: Date?
    public init(service: String, modified: Date?) {
      self.service = service
      self.modified = modified
    }
  }

  public let home: String
  /// The default state file's account ($HOME/.claude.json).
  public let defaultCodeAccount: AccountObservation
  /// Directories named `.claude*` directly under home, except `.claude` itself.
  public let codeDirs: [CodeDir]
  /// The Desktop app's Application Support folder (holding `Claude`, `Claude-*`).
  public let desktopSupportDir: String
  /// Dirs under the support folder named `Claude` or `Claude-*`, each with its config.json account.
  public let desktopDirs: [DesktopDir]
  public let keychainItems: [KeychainItem]

  public init(
    home: String, defaultCodeAccount: AccountObservation, codeDirs: [CodeDir], desktopSupportDir: String,
    desktopDirs: [DesktopDir], keychainItems: [KeychainItem]
  ) {
    self.home = home
    self.defaultCodeAccount = defaultCodeAccount
    self.codeDirs = codeDirs
    self.desktopSupportDir = desktopSupportDir
    self.desktopDirs = desktopDirs
    self.keychainItems = keychainItems
  }
}

/// A proposed profile, for the user to confirm, edit or discard.
public struct ProfileProposal: Equatable, Sendable {
  public enum Expected: Equatable, Sendable {
    /// Both halves (or the only half) agree on this account.
    case agreed(AccountID)
    /// The halves are on different accounts: the user must pick; never pinned silently.
    case choose([AccountID])
    /// No half carries an account.
    case none
  }

  public var name: String
  public var code: CodeHalf?
  public var desktop: DesktopHalf?
  public var expected: Expected
  /// Code halves this Desktop half could pair with when the account alone does not decide.
  public var pairingCandidates: [CodeHalf]
}

public struct DiscoveryResult: Equatable, Sendable {
  public let proposals: [ProfileProposal]
  /// Code dirs found but not signed in (no account and no Keychain item).
  public let notSignedIn: [String]
  /// Claude credential items that match no proposed Code half.
  public let orphanItems: [DiscoverySnapshot.KeychainItem]
}

public enum Discovery {
  public static func propose(_ snapshot: DiscoverySnapshot) -> DiscoveryResult {
    let items = Dictionary(
      snapshot.keychainItems.map { ($0.service, $0) }, uniquingKeysWith: { a, _ in a })
    var usedItems: Set<String> = []
    var proposals: [ProfileProposal] = []

    // The default profile: fixed halves by definition, never paired by account.
    let defaultDesktopPath = snapshot.desktopSupportDir + "/Claude"
    let defaultDesktop = snapshot.desktopDirs.first {
      $0.path == defaultDesktopPath && $0.account != .missing
    }
    let defaultItem = items[KeychainItemName.forDefaultProfile.service]
    let defaultCodeSignedIn = snapshot.defaultCodeAccount.accountID != nil || defaultItem != nil
    if defaultItem != nil { usedItems.insert(KeychainItemName.baseService) }
    if defaultCodeSignedIn || defaultDesktop != nil {
      let code =
        defaultCodeSignedIn
        ? CodeHalf(isDefault: true, path: snapshot.home + "/.claude", configDirStrings: []) : nil
      let desktop = defaultDesktop.map { DesktopHalf(isDefault: true, dataDir: $0.path) }
      proposals.append(
        ProfileProposal(
          name: "Default", code: code, desktop: desktop,
          expected: expectation(
            code.map { _ in snapshot.defaultCodeAccount }, desktop.map { _ in defaultDesktop!.account }),
          pairingCandidates: []))
    }

    // Non-default Code halves: proposed only when signed in.
    var codeHalves: [(half: CodeHalf, account: AccountObservation)] = []
    var notSignedIn: [String] = []
    for dir in snapshot.codeDirs.sorted(by: { $0.path < $1.path }) {
      let spellings = spellingsOf(dir, home: snapshot.home)
      let matched =
        spellings
        .compactMap { s in items[KeychainItemName.forConfigDir(s).service].map { (s, $0) } }
        .sorted { ($0.1.modified ?? .distantPast) > ($1.1.modified ?? .distantPast) }
      guard dir.account.accountID != nil || !matched.isEmpty else {
        notSignedIn.append(dir.path)
        continue
      }
      for (_, item) in matched { usedItems.insert(item.service) }
      let preferred = matched.map(\.0) + spellings.filter { s in !matched.contains { $0.0 == s } }
      codeHalves.append(
        (CodeHalf(isDefault: false, path: dir.path, configDirStrings: dedupe(preferred)), dir.account))
    }

    // Non-default Desktop halves, paired with a Code half only when exactly one shares its account.
    var pairedCode: Set<String> = []
    let desktops = snapshot.desktopDirs
      .filter { $0.path != defaultDesktopPath && $0.account != .missing }
      .sorted { $0.path < $1.path }
    for dir in desktops {
      let desktop = DesktopHalf(isDefault: false, dataDir: dir.path)
      let sameAccount = codeHalves.filter {
        $0.account.accountID != nil && $0.account.accountID == dir.account.accountID
      }
      if sameAccount.count == 1, let match = sameAccount.first {
        pairedCode.insert(match.half.path)
        proposals.append(
          ProfileProposal(
            name: suffixName(dir.path, prefix: "Claude-"), code: match.half, desktop: desktop,
            expected: expectation(match.account, dir.account), pairingCandidates: []))
      } else {
        proposals.append(
          ProfileProposal(
            name: suffixName(dir.path, prefix: "Claude-"), code: nil, desktop: desktop,
            expected: expectation(nil, dir.account), pairingCandidates: sameAccount.map(\.half)))
      }
    }
    for (half, account) in codeHalves where !pairedCode.contains(half.path) {
      proposals.append(
        ProfileProposal(
          name: suffixName(half.path, prefix: ".claude-"), code: half, desktop: nil,
          expected: expectation(account, nil), pairingCandidates: []))
    }

    let orphans = snapshot.keychainItems.filter {
      guard let kind = KeychainItemName.classify($0.service) else { return false }
      if case .configDir = kind { return !usedItems.contains($0.service) }
      return false
    }
    return DiscoveryResult(proposals: proposals, notSignedIn: notSignedIn, orphanItems: orphans)
  }

  /// The spellings a user may have exported for one dir: absolute, trailing slash, `~`, resolved.
  static func spellingsOf(_ dir: DiscoverySnapshot.CodeDir, home: String) -> [String] {
    var spellings = [dir.path, dir.path + "/"]
    if dir.path.hasPrefix(home + "/") { spellings.append("~" + dir.path.dropFirst(home.count)) }
    if let resolved = dir.resolvedPath, resolved != dir.path { spellings.append(resolved) }
    return dedupe(spellings)
  }

  static func expectation(_ code: AccountObservation?, _ desktop: AccountObservation?)
    -> ProfileProposal.Expected
  {
    let ids = [code?.accountID, desktop?.accountID].compactMap { $0 }
    let distinct = Array(Set(ids)).sorted()
    switch distinct.count {
    case 0: return .none
    case 1: return .agreed(distinct[0])
    default: return .choose(distinct)
    }
  }

  static func suffixName(_ path: String, prefix: String) -> String {
    let last = (path as NSString).lastPathComponent
    return last.hasPrefix(prefix) ? String(last.dropFirst(prefix.count)) : last
  }

  static func dedupe(_ values: [String]) -> [String] {
    var seen: Set<String> = []
    return values.filter { seen.insert($0).inserted }
  }
}
