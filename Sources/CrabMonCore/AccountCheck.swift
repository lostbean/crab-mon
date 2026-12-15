import Foundation

/// The account check (brief §5, Account check): what each half of a profile is signed in to,
/// against the profile's expected account.
public enum HalfStatus: Hashable, Sendable {
  case matches
  /// The half is on another account than the profile expects.
  case mismatch(AccountID)
  /// The half's file carries no account, or its Keychain credential is gone.
  case signedOut
  /// The half's dir or file is gone.
  case missing
  /// The profile has no expected account yet; the half is on this one.
  case noExpectedAccount(AccountID?)
  /// The default Code half while Desktop-embedded sessions run, on the expected account or with no
  /// account to compare: its state follows Desktop.
  case sharedWithDesktop
  /// API key or cloud provider: no account to check.
  case notChecked

  public var isWarning: Bool {
    switch self {
    case .mismatch, .signedOut, .missing: true
    default: false
    }
  }
}

public enum Half: String, Hashable, Codable, Sendable {
  case code
  case desktop
}

public struct HalfObservation: Sendable, Equatable {
  public var account: AccountObservation
  /// For a Code half: whether its Keychain credential item exists (name only).
  public var keychainItemPresent: Bool?
  public var loginKind: LoginKind

  public init(account: AccountObservation, keychainItemPresent: Bool? = nil, loginKind: LoginKind = .oauth) {
    self.account = account
    self.keychainItemPresent = keychainItemPresent
    self.loginKind = loginKind
  }
}

public enum AccountCheck {
  public static func status(
    expected: AccountID?, observation: HalfObservation, isDefaultCode: Bool = false,
    embeddedSessionsRunning: Bool = false
  ) -> HalfStatus {
    if observation.loginKind == .apiKey || observation.loginKind == .cloudProvider { return .notChecked }
    // While Desktop-embedded sessions run, the default dir's state follows Desktop, so it can't be
    // read as a sign-out or a missing file. An account other than the expected one still warns: a
    // second Desktop instance can switch the shared dir to its own account.
    if isDefaultCode && embeddedSessionsRunning {
      if case .account(let id) = observation.account, let expected, id != expected { return .mismatch(id) }
      return .sharedWithDesktop
    }
    switch observation.account {
    case .missing: return .missing
    case .unreadable: return expected == nil ? .noExpectedAccount(nil) : .matches
    case .signedOut: return .signedOut
    case .account(let id):
      if observation.keychainItemPresent == false { return .signedOut }
      guard let expected else { return .noExpectedAccount(id) }
      return id == expected ? .matches : .mismatch(id)
    }
  }
}

/// A warning a user can acknowledge. Its key changes whenever what it reports changes, so an
/// acknowledged warning re-raises only on change (brief §5, Account check).
public struct AccountWarning: Hashable, Sendable {
  public let profileID: UUID
  public let half: Half
  public let status: HalfStatus

  public init(profileID: UUID, half: Half, status: HalfStatus) {
    self.profileID = profileID
    self.half = half
    self.status = status
  }

  public var key: String {
    let detail: String
    switch status {
    case .mismatch(let id): detail = "mismatch:" + id.raw
    case .signedOut: detail = "signedOut"
    case .missing: detail = "missing"
    default: detail = "ok"
    }
    return "\(profileID.uuidString)/\(half.rawValue)/\(detail)"
  }

  public func message(profileName: String, label: (AccountID) -> String) -> (title: String, fix: String) {
    let side = half == .code ? "Claude Code" : "Claude Desktop"
    switch status {
    case .mismatch(let id):
      return (
        "\(profileName): \(side) is on \(label(id))",
        half == .code
          ? "Run claude /login in this profile's terminal with the expected account, or re-pin the expected account."
          : "Sign in to the expected account in this Desktop instance, or re-pin the expected account."
      )
    case .signedOut:
      return ("\(profileName): \(side) is signed out", "Sign in again in this profile's \(side).")
    case .missing:
      return (
        "\(profileName): \(side) folder is missing",
        "Restore the folder, or edit the profile to point at where it moved."
      )
    default:
      return ("\(profileName): \(side) is fine", "")
    }
  }
}
