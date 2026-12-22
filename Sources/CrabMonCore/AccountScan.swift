import Foundation

/// Pulls one account ID out of a Claude file without parsing the rest (brief §4, Readers keep
/// only their named fields). Files can be megabytes, are rewritten every few seconds, and hold
/// tokens; the scan searches with `Data.range(of:)` and keeps only the named value.
public enum AccountScan {
  /// A Code state file (`.claude.json`): `oauthAccount.accountUuid`.
  public static func codeAccount(_ data: Data) -> AccountObservation {
    guard looksLikeJSONObject(data) else { return .unreadable }
    guard let object = accountObject(data),
      let id = stringValue(of: #""accountUuid""#, in: data, within: object)
    else { return .signedOut }
    return .account(AccountID(id))
  }

  /// A Code state file's `oauthAccount.organizationUuid`, when the file is on `account`.
  public static func codeOrganization(_ data: Data, of account: AccountID) -> String? {
    guard codeAccount(data).accountID == account, let object = accountObject(data) else { return nil }
    return stringValue(of: #""organizationUuid""#, in: data, within: object)
  }

  private static func accountObject(_ data: Data) -> Range<Data.Index>? {
    guard let start = valueStart(after: #""oauthAccount""#, in: data, within: data.indices),
      data[start] == UInt8(ascii: "{")
    else { return nil }
    // The account object is small; stop looking well before the rest of the file.
    let limit = min(data.endIndex, start + 8192)
    return start..<(matchingBrace(data, from: start, limit: limit) ?? limit)
  }

  /// A Desktop `config.json`: top-level `lastKnownAccountUuid`.
  public static func desktopAccount(_ data: Data) -> AccountObservation {
    guard looksLikeJSONObject(data) else { return .unreadable }
    guard let id = stringValue(of: #""lastKnownAccountUuid""#, in: data, within: data.indices) else {
      return .signedOut
    }
    return .account(AccountID(id))
  }

  static func looksLikeJSONObject(_ data: Data) -> Bool {
    guard let first = data.firstIndex(where: { !isSpace($0) }),
      let last = data.lastIndex(where: { !isSpace($0) })
    else { return false }
    // A file caught mid-write is usually truncated: the closing brace is missing.
    return data[first] == UInt8(ascii: "{") && data[last] == UInt8(ascii: "}")
  }

  static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 }

  /// The index of the first non-space byte after `"key"` and its colon.
  static func valueStart(after key: String, in data: Data, within range: Range<Data.Index>) -> Int? {
    let needle = Data(key.utf8)
    var searchFrom = range.lowerBound
    while searchFrom < range.upperBound,
      let found = data.range(of: needle, in: searchFrom..<range.upperBound)
    {
      var cursor = found.upperBound
      while cursor < range.upperBound, isSpace(data[cursor]) { cursor += 1 }
      if cursor < range.upperBound, data[cursor] == UInt8(ascii: ":") {
        cursor += 1
        while cursor < range.upperBound, isSpace(data[cursor]) { cursor += 1 }
        return cursor < range.upperBound ? cursor : nil
      }
      searchFrom = found.lowerBound + 1
    }
    return nil
  }

  static func stringValue(of key: String, in data: Data, within range: Range<Data.Index>) -> String? {
    guard let value = valueStart(after: key, in: data, within: range), data[value] == UInt8(ascii: "\"")
    else {
      return nil
    }
    var cursor = value + 1
    while cursor < range.upperBound, data[cursor] != UInt8(ascii: "\"") {
      if data[cursor] == UInt8(ascii: "\\") { return nil }  // IDs never need escapes
      cursor += 1
    }
    guard cursor < range.upperBound, cursor > value + 1 else { return nil }
    return String(decoding: data[(value + 1)..<cursor], as: UTF8.self)
  }

  static func matchingBrace(_ data: Data, from start: Int, limit: Int) -> Int? {
    var depth = 0
    var inString = false
    var index = start
    while index < limit {
      let byte = data[index]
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
