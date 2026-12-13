import Foundation

/// Why a source has no fresh value (brief §4, Error states). Each case names one next step.
public enum SourceProblem: String, CaseIterable, Equatable, Sendable, Error {
  case offline
  case transient
  case rateLimited
  case tokenExpired
  case noToken
  case notAvailableForPlan
  case accessDenied
  case timedOut
  case contractChanged
  case usageOff

  public static func forHTTPStatus(_ status: Int) -> SourceProblem? {
    switch status {
    case 200..<300: nil
    case 401: .tokenExpired
    case 403: .notAvailableForPlan
    case 429: .rateLimited
    case 500..<600, 408: .transient
    default: .contractChanged
    }
  }

  public var label: String {
    switch self {
    case .offline: "offline"
    case .transient: "temporarily unavailable"
    case .rateLimited: "rate limited"
    case .tokenExpired: "token expired"
    case .noToken: "no usage source"
    case .notAvailableForPlan: "not available for this plan"
    case .accessDenied: "Keychain access needed"
    case .timedOut: "timed out"
    case .contractChanged: "contract changed"
    case .usageOff: "usage off"
    }
  }

  public var nextStep: String {
    switch self {
    case .offline: "Figures resume when the network is back."
    case .transient: "Retrying with backoff."
    case .rateLimited: "Backing off; the next poll waits longer."
    case .tokenExpired: "Use Claude Code with this account once; its token is refreshed there."
    case .noToken: "Sign in to Claude Code with this account (claude /login) in this profile's config dir."
    case .notAvailableForPlan: "This login type has no usage figures."
    case .accessDenied: "Allow access when macOS asks, or check the Keychain item in Diagnostics."
    case .timedOut: "Will retry on the next poll; see Diagnostics if it repeats."
    case .contractChanged: "Claude changed something crab-mon reads. Update crab-mon."
    case .usageOff: "Turn on usage polling for this account to see figures."
    }
  }
}

/// Raises "contract changed" only when parsing fails twice at least 2 s apart, so a file caught
/// mid-write or one odd response is not reported as a Claude change (brief §4, Error states).
public struct ContractChangeTracker: Sendable {
  private var firstFailure: Date?

  public init() {}

  public mutating func recordParseFailure(at time: Date) -> Bool {
    guard let first = firstFailure else {
      firstFailure = time
      return false
    }
    return time.timeIntervalSince(first) >= 2
  }

  public mutating func recordSuccess() { firstFailure = nil }
}
