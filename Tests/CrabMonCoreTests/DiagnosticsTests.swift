import Foundation
import Testing

@testable import CrabMonCore

@Suite struct DiagnosticsTests {
  @Test func redactsHomeAndAccountIDs() {
    var input = DiagnosticsInput()
    input.home = "/Users/alice"
    input.versions = [("Claude Desktop", "/Users/alice/Applications/Claude.app 1.2")]
    input.profiles = [
      .init(
        name: "work", configDirStrings: ["/Users/alice/.claude-work"], codePath: "/Users/alice/.claude-work",
        keychainItem: "Claude Code-credentials-be865d75", keychainModified: nil, desktopDir: nil,
        expected: AccountID("11111111-2222-3333-4444-555555555555"), codeAccount: nil, desktopAccount: nil,
        codeStatus: "matches", desktopStatus: nil, loginKind: "oauth", hotkey: "⌃⌥2")
    ]
    input.sessions = [
      .init(
        pid: 5, profile: "work", embedded: false, cwd: "/Users/alice/code/x", status: "busy", version: "2.1")
    ]
    let text = DiagnosticsReport.text(input)
    #expect(!text.contains("/Users/alice"))
    #expect(text.contains("~/.claude-work"))
    #expect(text.contains("~/code/x"))
    #expect(!text.contains("11111111-2222"))
    #expect(text.contains(Redact.account(AccountID("11111111-2222-3333-4444-555555555555"))))
  }

  @Test func pathRedactionOnlyAtTheHomeBoundary() {
    #expect(Redact.path("/Users/alice2/x", home: "/Users/alice") == "/Users/alice2/x")
    #expect(Redact.path("/Users/alice", home: "/Users/alice") == "~")
  }
}
