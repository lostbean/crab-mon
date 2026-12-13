import Foundation

/// The shape of a credential blob without its values: key paths, size and the Claude token's expiry
/// (`claudeAiOauth.expiresAt`; other entries such as MCP logins carry their own expiries, which are ignored).
/// Used by the probe and by Diagnostics; it never holds a token string (brief §4, Secrets).
public struct CredentialShape: Equatable, Sendable, CustomStringConvertible {
  public let byteCount: Int
  public let isJSON: Bool
  public let keyPaths: [String]
  public let expiresAt: Date?

  public static func inspect(_ data: Data) -> CredentialShape? {
    let trimmed = data.last == 0x0a ? data.dropLast() : data
    guard let object = try? JSONSerialization.jsonObject(with: trimmed) as? [String: Any] else {
      return CredentialShape(byteCount: trimmed.count, isJSON: false, keyPaths: [], expiresAt: nil)
    }
    var paths: [String] = []
    var expiry: Date?
    func walk(_ dict: [String: Any], _ prefix: String) {
      for (key, value) in dict {
        let path = prefix.isEmpty ? key : "\(prefix).\(key)"
        paths.append(path)
        if let nested = value as? [String: Any] { walk(nested, path) }
        if path == "claudeAiOauth.expiresAt" || path == "expiresAt", let number = value as? NSNumber {
          let raw = number.doubleValue
          expiry = Date(timeIntervalSince1970: raw > 10_000_000_000 ? raw / 1000 : raw)
        }
      }
    }
    walk(object, "")
    return CredentialShape(
      byteCount: trimmed.count, isJSON: true, keyPaths: paths.sorted(), expiresAt: expiry)
  }

  public var description: String {
    "CredentialShape(bytes: \(byteCount), json: \(isJSON), keys: \(keyPaths), expiresAt: \(String(describing: expiresAt)))"
  }
}
