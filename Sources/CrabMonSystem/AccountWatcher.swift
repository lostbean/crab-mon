import CrabMonCore
import Darwin
import Foundation

/// Watches each profile half's account (brief §5, Account check). Each tick costs one `stat` per
/// watched file; a file is re-read and scanned only when its inode, size or mtime changed.
/// Keychain presence is asked by item name when the login keychain file's stamp changed (deleting
/// an item rewrites the file), when a Code state file changed, or every 60 s for items kept
/// elsewhere. That puts a removed item's sign-out on the next 5 s tick (brief §2, Drift).
public final class AccountWatcher: @unchecked Sendable {
  public struct ProfileStatus: Equatable, Sendable {
    public let profileID: UUID
    public var code: HalfStatus?
    public var desktop: HalfStatus?
    public var codeAccount: AccountID?
    public var desktopAccount: AccountID?
    public var loginKind: LoginKind
    /// When Desktop last saved its usage figures, so new ones are read at once.
    public var desktopUsageSaved: Date?

    public init(
      profileID: UUID, code: HalfStatus? = nil, desktop: HalfStatus? = nil, codeAccount: AccountID? = nil,
      desktopAccount: AccountID? = nil, loginKind: LoginKind = .unknown
    ) {
      self.profileID = profileID
      self.code = code
      self.desktop = desktop
      self.codeAccount = codeAccount
      self.desktopAccount = desktopAccount
      self.loginKind = loginKind
    }
  }

  struct FileStamp: Equatable {
    let inode: UInt64
    let size: Int64
    let mtime: timespec

    static func == (a: FileStamp, b: FileStamp) -> Bool {
      a.inode == b.inode && a.size == b.size && a.mtime.tv_sec == b.mtime.tv_sec
        && a.mtime.tv_nsec == b.mtime.tv_nsec
    }
  }

  private let home: String
  private let keychainExists: @Sendable (String) -> Bool?
  private var stamps: [String: FileStamp?] = [:]
  private var observations: [String: AccountObservation] = [:]
  private var keychainPresence: [String: Bool] = [:]
  private var lastKeychainCheck = Date.distantPast
  private var keychainFileStamp: FileStamp??
  private var loginKinds: [String: LoginKind] = [:]
  private var embeddedRunning = false
  private var sessionsStamp: FileStamp??

  public init(
    home: String = NSHomeDirectory(),
    keychainExists: @escaping @Sendable (String) -> Bool? = { KeychainCatalog.itemExists(service: $0) }
  ) {
    self.home = home
    self.keychainExists = keychainExists
  }

  /// One pass. Call on the 5 s tick; returns every profile's status.
  public func check(_ profiles: [Profile], now: Date = Date()) -> [ProfileStatus] {
    var codeChanged = false
    for profile in profiles {
      if let code = profile.code {
        if refresh(code.stateFile(home: home), scan: AccountScan.codeAccount) {
          codeChanged = true
          loginKinds[code.path] = nil
        }
      }
      if let desktop = profile.desktop { _ = refresh(desktop.configFile, scan: AccountScan.desktopAccount) }
    }
    let keychainStamp = Self.stamp(home + "/Library/Keychains/login.keychain-db")
    let keychainFileChanged = keychainFileStamp.map { $0 != keychainStamp } ?? true
    keychainFileStamp = .some(keychainStamp)
    if codeChanged || keychainFileChanged || now.timeIntervalSince(lastKeychainCheck) >= 60 {
      lastKeychainCheck = now
      for code in profiles.compactMap(\.code) {
        let service = code.keychainItem.service
        if let exists = keychainExists(service) { keychainPresence[service] = exists }
      }
    }
    if profiles.contains(where: { $0.code?.isDefault == true }) { refreshEmbeddedSessions() }

    return profiles.map { profile in
      var status = ProfileStatus(profileID: profile.id, loginKind: .unknown)
      if let code = profile.code {
        let account = observations[code.stateFile(home: home)] ?? .missing
        let present = keychainPresence[code.keychainItem.service]
        let kind = loginKind(for: code, present: present ?? false)
        status.loginKind = kind
        status.codeAccount = account.accountID
        let dirMissing = !code.isDefault && !FileManager.default.fileExists(atPath: code.path)
        status.code = AccountCheck.status(
          expected: profile.expectedAccount,
          observation: HalfObservation(
            account: dirMissing ? .missing : account, keychainItemPresent: present, loginKind: kind),
          isDefaultCode: code.isDefault, embeddedSessionsRunning: embeddedRunning)
      }
      if let desktop = profile.desktop {
        let account = observations[desktop.configFile] ?? .missing
        status.desktopAccount = account.accountID
        status.desktopUsageSaved = Self.stamp(DesktopUsageReader.file(in: desktop.dataDir)).map {
          Date(timeIntervalSince1970: Double($0.mtime.tv_sec) + Double($0.mtime.tv_nsec) / 1e9)
        }
        status.desktop = AccountCheck.status(
          expected: profile.expectedAccount, observation: HalfObservation(account: account))
      }
      return status
    }
  }

  /// Re-reads `path` when its stamp changed. An unreadable read (mid-write) keeps the last value.
  private func refresh(_ path: String, scan: (Data) -> AccountObservation) -> Bool {
    let stamp = Self.stamp(path)
    if let previous = stamps[path], previous == stamp { return false }
    stamps[path] = stamp
    guard stamp != nil, let data = FileManager.default.contents(atPath: path) else {
      observations[path] = .missing
      return true
    }
    let observation = scan(data)
    if observation == .unreadable, let last = observations[path], last != .missing {
      stamps[path] = FileStamp?.none  // force a re-read on the next tick
      return false
    }
    let changed = observations[path] != observation
    observations[path] = observation
    return changed
  }

  private func loginKind(for code: CodeHalf, present: Bool) -> LoginKind {
    if let kind = loginKinds[code.path] { return kind }
    let state = FileManager.default.contents(atPath: code.stateFile(home: home))
    let settings = FileManager.default.contents(atPath: code.path + "/settings.json")
    let kind = LoginKind.classify(stateFile: state, settingsFile: settings, hasKeychainItem: present)
    loginKinds[code.path] = kind
    return kind
  }

  /// Desktop-embedded sessions write `entrypoint: claude-desktop` session files into the default
  /// config dir (docs/probe-findings.md). The dir is re-listed only when it changes; liveness is
  /// re-checked by PID each tick.
  private var embeddedPIDs: Set<Int32> = []

  private func refreshEmbeddedSessions() {
    let dir = home + "/.claude/sessions"
    let stamp = Self.stamp(dir)
    if sessionsStamp == nil || sessionsStamp! != stamp {
      sessionsStamp = .some(stamp)
      embeddedPIDs = []
      let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
      for name in names where name.hasSuffix(".json") {
        guard let pid = Int32(name.dropLast(5)),
          let data = FileManager.default.contents(atPath: dir + "/" + name),
          data.range(of: Data(#""entrypoint":"claude-desktop""#.utf8)) != nil
            || data.range(of: Data(#""entrypoint": "claude-desktop""#.utf8)) != nil
        else { continue }
        embeddedPIDs.insert(pid)
      }
    }
    embeddedPIDs = embeddedPIDs.filter { kill($0, 0) == 0 || errno == EPERM }
    embeddedRunning = !embeddedPIDs.isEmpty
  }

  static func stamp(_ path: String) -> FileStamp? {
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return FileStamp(inode: UInt64(info.st_ino), size: Int64(info.st_size), mtime: info.st_mtimespec)
  }
}
