import CrabMonCore
import Foundation
import Security

/// Lists Claude Code Keychain items by service name and modification date only.
/// Reading attributes needs no access to the secret and raises no prompt.
public enum KeychainCatalog {
  public struct Entry: Sendable {
    public let service: String
    public let kind: KeychainItemName.Kind
    public let modified: Date?
  }

  public static func claudeItems() -> [Entry] {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecMatchLimit as String: kSecMatchLimitAll,
      kSecReturnAttributes as String: true,
    ]
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
      let items = result as? [[String: Any]]
    else { return [] }
    return items.compactMap { attributes in
      guard let service = attributes[kSecAttrService as String] as? String,
        let kind = KeychainItemName.classify(service)
      else { return nil }
      return Entry(
        service: service, kind: kind, modified: attributes[kSecAttrModificationDate as String] as? Date)
    }.sorted { $0.service < $1.service }
  }

  /// Whether one item exists, by service name, without touching its secret. `nil` when the
  /// Keychain could not be asked (locked, or another error).
  public static func itemExists(service: String) -> Bool? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecMatchLimit as String: kSecMatchLimitOne,
      kSecReturnAttributes as String: true,
    ]
    var result: CFTypeRef?
    switch SecItemCopyMatching(query as CFDictionary, &result) {
    case errSecSuccess: return true
    case errSecItemNotFound: return false
    default: return nil
    }
  }
}
