import Foundation

/// An account as Claude identifies it (`oauthAccount.accountUuid`, `lastKnownAccountUuid`).
public struct AccountID: Hashable, Codable, Sendable, Comparable {
  public let raw: String
  public init(_ raw: String) { self.raw = raw }
  public static func < (a: AccountID, b: AccountID) -> Bool { a.raw < b.raw }
}

/// What a profile half's account file says right now.
public enum AccountObservation: Hashable, Sendable {
  case account(AccountID)
  /// The file exists but carries no account (never signed in, or signed out).
  case signedOut
  /// The dir or file does not exist.
  case missing
  /// The file exists but could not be parsed (possibly mid-write).
  case unreadable

  public var accountID: AccountID? {
    if case .account(let id) = self { return id }
    return nil
  }
}

/// The Claude Code half of a profile (brief §5, Profiles).
public struct CodeHalf: Hashable, Codable, Sendable {
  /// The default profile: CLAUDE_CONFIG_DIR absent, state at $HOME/.claude.json, unsuffixed Keychain item.
  public let isDefault: Bool
  /// The config dir's absolute path.
  public let path: String
  /// Accepted CLAUDE_CONFIG_DIR strings, the first one preferred; empty for the default profile.
  public let configDirStrings: [String]

  public init(isDefault: Bool, path: String, configDirStrings: [String]) {
    self.isDefault = isDefault
    self.path = path
    self.configDirStrings = configDirStrings
  }

  /// The Keychain item holding this half's credential.
  public var keychainItem: KeychainItemName {
    isDefault ? .forDefaultProfile : .forConfigDir(configDirStrings.first ?? path)
  }

  /// The file holding `oauthAccount`, given the user's home dir.
  public func stateFile(home: String) -> String {
    isDefault ? home + "/.claude.json" : path + "/.claude.json"
  }
}

/// The Claude Desktop half of a profile.
public struct DesktopHalf: Hashable, Codable, Sendable {
  /// The default instance: started without --user-data-dir.
  public let isDefault: Bool
  public let dataDir: String

  public init(isDefault: Bool, dataDir: String) {
    self.isDefault = isDefault
    self.dataDir = dataDir
  }

  public var configFile: String { dataDir + "/config.json" }
}

/// A confirmed profile. Either half is optional, never both (brief §5, Profiles).
public struct Profile: Hashable, Codable, Sendable, Identifiable {
  public let id: UUID
  public var name: String
  public var colorIndex: Int
  public var code: CodeHalf?
  public var desktop: DesktopHalf?
  public var expectedAccount: AccountID?
  public var hotkey: Hotkey?

  public init(
    id: UUID = UUID(), name: String, colorIndex: Int, code: CodeHalf?, desktop: DesktopHalf?,
    expectedAccount: AccountID?, hotkey: Hotkey? = nil
  ) {
    self.id = id
    self.name = name
    self.colorIndex = colorIndex
    self.code = code
    self.desktop = desktop
    self.expectedAccount = expectedAccount
    self.hotkey = hotkey
  }

  public var isDefault: Bool { code?.isDefault == true || desktop?.isDefault == true }
}
