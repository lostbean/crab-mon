import CryptoKit
import Foundation

/// Claude internal: how Claude Code names its Keychain credential items (brief §4, Claude internals).
/// The default profile (CLAUDE_CONFIG_DIR absent) uses the bare service name. Any other profile uses
/// the bare name plus "-" and the first 8 hex digits of SHA-256 of the literal CLAUDE_CONFIG_DIR string,
/// so "~/x", "/Users/u/x" and "/Users/u/x/" are three different items.
public struct KeychainItemName: Hashable, Sendable {
  public static let baseService = "Claude Code-credentials"

  public let service: String

  public static let forDefaultProfile = KeychainItemName(service: baseService)

  public static func forConfigDir(_ literal: String) -> KeychainItemName {
    let digest = SHA256.hash(data: Data(literal.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return KeychainItemName(service: "\(baseService)-\(hex.prefix(8))")
  }

  public enum Kind: Equatable, Sendable {
    case defaultProfile
    case configDir(suffix: String)
    case overflow(name: String)
    /// A Claude Code item that is not a credential (for example "Claude Code-write-check").
    case other
  }

  /// Classifies a Keychain service name; nil when it is not a Claude Code item.
  public static func classify(_ service: String) -> Kind? {
    guard service.hasPrefix("Claude Code") else { return nil }
    if service == baseService { return .defaultProfile }
    guard service.hasPrefix(baseService + "-") else { return .other }
    let rest = String(service.dropFirst(baseService.count + 1))
    if rest.hasPrefix("overflow-") { return .overflow(name: String(rest.dropFirst("overflow-".count))) }
    let isHex8 = rest.count == 8 && rest.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    return isHex8 ? .configDir(suffix: rest) : .other
  }
}
