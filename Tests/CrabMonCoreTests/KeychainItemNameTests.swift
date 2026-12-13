import Testing

@testable import CrabMonCore

@Suite struct KeychainItemNameTests {
  @Test func defaultProfileHasNoSuffix() {
    #expect(KeychainItemName.forDefaultProfile.service == "Claude Code-credentials")
  }

  @Test func suffixIsFirstEightHexOfSHA256OfTheLiteralString() {
    #expect(
      KeychainItemName.forConfigDir("/Users/alice/.claude-work").service
        == "Claude Code-credentials-be865d75")
  }

  @Test func differentSpellingsOfOneDirGiveDifferentItems() {
    #expect(KeychainItemName.forConfigDir("~/.claude-work").service == "Claude Code-credentials-250d1b22")
    #expect(
      KeychainItemName.forConfigDir("/Users/alice/.claude-work/").service
        == "Claude Code-credentials-95672096")
  }

  @Test func classifiesKnownServiceNames() {
    #expect(KeychainItemName.classify("Claude Code-credentials") == .defaultProfile)
    #expect(KeychainItemName.classify("Claude Code-credentials-be865d75") == .configDir(suffix: "be865d75"))
    #expect(KeychainItemName.classify("Claude Code-credentials-overflow-a") == .overflow(name: "a"))
    #expect(KeychainItemName.classify("Claude Code-write-check") == .other)
    #expect(KeychainItemName.classify("Something else") == nil)
  }
}
