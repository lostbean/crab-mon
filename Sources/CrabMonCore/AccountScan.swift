import Foundation

/// Pulls one account ID out of a Claude file without parsing the rest (brief §4, Readers keep
/// only their named fields). Files can be megabytes and hold tokens; only the named value is kept.
public enum AccountScan {
  /// A Code state file (`.claude.json`): `oauthAccount.accountUuid`.
  public static func codeAccount(_ data: Data) -> AccountObservation {
    let bytes = [UInt8](data)
    guard looksLikeJSONObject(bytes) else { return .unreadable }
    guard let objectStart = valueStart(after: Array(#""oauthAccount""#.utf8), in: bytes, from: 0) else {
      return .signedOut
    }
    guard bytes[objectStart] == UInt8(ascii: "{") else { return .signedOut }
    // The account object is small; stop looking well before the rest of the file.
    let window = min(bytes.count, objectStart + 8192)
    let end = matchingBrace(bytes, from: objectStart, limit: window) ?? window
    guard let id = stringValue(of: Array(#""accountUuid""#.utf8), in: bytes, from: objectStart, to: end)
    else {
      return .signedOut
    }
    return .account(AccountID(id))
  }

  /// A Desktop `config.json`: top-level `lastKnownAccountUuid`.
  public static func desktopAccount(_ data: Data) -> AccountObservation {
    let bytes = [UInt8](data)
    guard looksLikeJSONObject(bytes) else { return .unreadable }
    guard
      let id = stringValue(of: Array(#""lastKnownAccountUuid""#.utf8), in: bytes, from: 0, to: bytes.count)
    else { return .signedOut }
    return .account(AccountID(id))
  }

  static func looksLikeJSONObject(_ bytes: [UInt8]) -> Bool {
    guard let first = bytes.first(where: { !isSpace($0) }), let last = bytes.last(where: { !isSpace($0) })
    else {
      return false
    }
    // A file caught mid-write is usually truncated: the closing brace is missing.
    return first == UInt8(ascii: "{") && last == UInt8(ascii: "}")
  }

  static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 }

  /// The index of the first non-space byte after `"key"` and its colon.
  static func valueStart(after key: [UInt8], in bytes: [UInt8], from start: Int) -> Int? {
    var index = start
    while let found = find(key, in: bytes, from: index, to: bytes.count) {
      var cursor = found + key.count
      while cursor < bytes.count, isSpace(bytes[cursor]) { cursor += 1 }
      if cursor < bytes.count, bytes[cursor] == UInt8(ascii: ":") {
        cursor += 1
        while cursor < bytes.count, isSpace(bytes[cursor]) { cursor += 1 }
        return cursor < bytes.count ? cursor : nil
      }
      index = found + 1
    }
    return nil
  }

  static func stringValue(of key: [UInt8], in bytes: [UInt8], from start: Int, to end: Int) -> String? {
    let slice = Array(bytes[start..<end])
    guard let value = valueStart(after: key, in: slice, from: 0), slice[value] == UInt8(ascii: "\"") else {
      return nil
    }
    var cursor = value + 1
    while cursor < slice.count, slice[cursor] != UInt8(ascii: "\"") {
      if slice[cursor] == UInt8(ascii: "\\") { return nil }  // IDs never need escapes
      cursor += 1
    }
    guard cursor < slice.count, cursor > value + 1 else { return nil }
    return String(decoding: slice[(value + 1)..<cursor], as: UTF8.self)
  }

  static func find(_ needle: [UInt8], in bytes: [UInt8], from start: Int, to end: Int) -> Int? {
    guard !needle.isEmpty, end - start >= needle.count else { return nil }
    var index = start
    while index <= end - needle.count {
      if bytes[index] == needle[0], Array(bytes[index..<(index + needle.count)]) == needle { return index }
      index += 1
    }
    return nil
  }

  static func matchingBrace(_ bytes: [UInt8], from start: Int, limit: Int) -> Int? {
    var depth = 0
    var inString = false
    var index = start
    while index < limit {
      let byte = bytes[index]
      if inString {
        if byte == UInt8(ascii: "\\") {
          index += 1
        } else if byte == UInt8(ascii: "\"") {
          inString = false
        }
      } else if byte == UInt8(ascii: "\"") {
        inString = true
      } else if byte == UInt8(ascii: "{") {
        depth += 1
      } else if byte == UInt8(ascii: "}") {
        depth -= 1
        if depth == 0 { return index }
      }
      index += 1
    }
    return nil
  }
}

/// How a Code dir signs in (brief §5, Profiles). Only OAuth gets usage and account warnings.
public enum LoginKind: String, Codable, Sendable {
  case oauth
  case apiKey
  case cloudProvider
  case unknown

  /// Decided from key names only: `oauthAccount` in the state file, `primaryApiKey` in the state
  /// file, or a cloud-provider switch named in `settings.json`; a Keychain credential means OAuth.
  public static func classify(stateFile: Data?, settingsFile: Data?, hasKeychainItem: Bool) -> LoginKind {
    if let state = stateFile, AccountScan.codeAccount(state).accountID != nil { return .oauth }
    if hasKeychainItem { return .oauth }
    if let state = stateFile, contains(#""primaryApiKey""#, in: state) { return .apiKey }
    if let settings = settingsFile {
      for key in ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"]
      where contains("\"\(key)\"", in: settings) {
        return .cloudProvider
      }
      if contains(#""apiKeyHelper""#, in: settings) { return .apiKey }
    }
    return .unknown
  }

  static func contains(_ text: String, in data: Data) -> Bool { data.range(of: Data(text.utf8)) != nil }
}
