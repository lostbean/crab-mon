import Foundation

/// The Claude subscription token from a Keychain credential blob, held in memory only.
/// Its descriptions never include the token (brief §4, Secrets).
public struct OAuthCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  private let accessToken: String
  public let expiresAt: Date?
  public let accountID: String?

  public enum ParseIssue: Error, Equatable, Sendable {
    case notJSON
    case noClaudeToken
  }

  public static func parse(_ data: Data) -> Result<OAuthCredential, ParseIssue> {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return .failure(.notJSON)
    }
    guard let oauth = object["claudeAiOauth"] as? [String: Any], let token = oauth["accessToken"] as? String,
      !token.isEmpty
    else { return .failure(.noClaudeToken) }
    let expiry = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    return .success(
      OAuthCredential(accessToken: token, expiresAt: expiry, accountID: oauth["accountUuid"] as? String))
  }

  /// A credential for another account can't give this account's usage (brief §4, Error states).
  public func problem(forAccount raw: String) -> SourceProblem? {
    guard let accountID, accountID != raw else { return nil }
    return .loginOnOtherAccount
  }

  public func isValid(at now: Date) -> Bool { expiresAt.map { $0 > now } ?? true }

  public var authorizationHeader: String { "Bearer \(accessToken)" }

  public var description: String {
    "OAuthCredential(expiresAt: \(String(describing: expiresAt)), token: <redacted>)"
  }
  public var debugDescription: String { description }
}
