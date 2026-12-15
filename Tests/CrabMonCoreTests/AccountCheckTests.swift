import Foundation
import Testing

@testable import CrabMonCore

@Suite struct AccountScanTests {
  @Test func readsTheOAuthAccountAndStopsThere() {
    let json =
      #"{"numStartups":3,"oauthAccount":{"emailAddress":"x","accountUuid":"acc-1","organizationUuid":"o"},"projects":{}}"#
    #expect(AccountScan.codeAccount(Data(json.utf8)) == .account(AccountID("acc-1")))
  }

  @Test func ignoresAnAccountUuidOutsideOAuthAccount() {
    let json = #"{"projects":{"/x":{"accountUuid":"other"}},"oauthAccount":{"accountUuid":"acc-2"}}"#
    #expect(AccountScan.codeAccount(Data(json.utf8)) == .account(AccountID("acc-2")))
    let signedOut = #"{"projects":{"/x":{"accountUuid":"other"}}}"#
    #expect(AccountScan.codeAccount(Data(signedOut.utf8)) == .signedOut)
  }

  @Test func nullOrEmptyOAuthAccountIsSignedOut() {
    #expect(AccountScan.codeAccount(Data(#"{"oauthAccount":null}"#.utf8)) == .signedOut)
    #expect(AccountScan.codeAccount(Data(#"{"oauthAccount":{}}"#.utf8)) == .signedOut)
  }

  @Test func truncatedFileIsUnreadable() {
    #expect(AccountScan.codeAccount(Data(#"{"oauthAccount":{"accountUuid":"a"#.utf8)) == .unreadable)
    #expect(AccountScan.codeAccount(Data()) == .unreadable)
  }

  @Test func readsDesktopLastKnownAccount() {
    let json = #"{"darkMode":"dark","oauth:tokenCache":"opaque","lastKnownAccountUuid":"acc-3"}"#
    #expect(AccountScan.desktopAccount(Data(json.utf8)) == .account(AccountID("acc-3")))
    #expect(AccountScan.desktopAccount(Data(#"{"darkMode":"dark"}"#.utf8)) == .signedOut)
  }

  @Test func loginKindFromKeyNamesOnly() {
    let oauth = Data(#"{"oauthAccount":{"accountUuid":"a"}}"#.utf8)
    let apiKey = Data(#"{"primaryApiKey":"sk-x"}"#.utf8)
    let bedrock = Data(#"{"env":{"CLAUDE_CODE_USE_BEDROCK":"1"}}"#.utf8)
    #expect(LoginKind.classify(stateFile: oauth, settingsFile: nil, hasKeychainItem: false) == .oauth)
    #expect(LoginKind.classify(stateFile: apiKey, settingsFile: nil, hasKeychainItem: false) == .apiKey)
    #expect(
      LoginKind.classify(stateFile: Data("{}".utf8), settingsFile: bedrock, hasKeychainItem: false)
        == .cloudProvider)
    #expect(
      LoginKind.classify(stateFile: Data("{}".utf8), settingsFile: nil, hasKeychainItem: true) == .oauth)
    #expect(LoginKind.classify(stateFile: nil, settingsFile: nil, hasKeychainItem: false) == .unknown)
  }
}

@Suite struct AccountCheckTests {
  let a = AccountID("a")
  let b = AccountID("b")

  @Test func matchAndMismatch() {
    #expect(AccountCheck.status(expected: a, observation: .init(account: .account(a))) == .matches)
    #expect(AccountCheck.status(expected: a, observation: .init(account: .account(b))) == .mismatch(b))
  }

  @Test func keychainItemGoneMeansSignedOutEvenIfTheStateFileStillNamesTheAccount() {
    let observation = HalfObservation(account: .account(a), keychainItemPresent: false)
    #expect(AccountCheck.status(expected: a, observation: observation) == .signedOut)
  }

  @Test func unreadableKeepsQuietAndMissingWarns() {
    #expect(AccountCheck.status(expected: a, observation: .init(account: .unreadable)) == .matches)
    #expect(AccountCheck.status(expected: a, observation: .init(account: .missing)) == .missing)
  }

  @Test func defaultCodeHalfIsSharedWhileEmbeddedSessionsRunOnTheExpectedAccount() {
    let status = AccountCheck.status(
      expected: a, observation: .init(account: .account(a)), isDefaultCode: true,
      embeddedSessionsRunning: true)
    #expect(status == .sharedWithDesktop)
    #expect(!status.isWarning)
  }

  @Test func aSharedDefaultCodeHalfOnAnotherAccountStillWarns() {
    // Another Desktop instance's built-in Claude Code switched the shared default dir.
    let status = AccountCheck.status(
      expected: a, observation: .init(account: .account(b)), isDefaultCode: true,
      embeddedSessionsRunning: true)
    #expect(status == .mismatch(b))
    #expect(status.isWarning)
  }

  @Test func apiKeyDirsRaiseNothing() {
    let status = AccountCheck.status(expected: a, observation: .init(account: .signedOut, loginKind: .apiKey))
    #expect(status == .notChecked)
  }

  @Test func noExpectedAccountIsNotAWarning() {
    let status = AccountCheck.status(expected: nil, observation: .init(account: .account(b)))
    #expect(status == .noExpectedAccount(b))
    #expect(!status.isWarning)
  }

  @Test func acknowledgedWarningReRaisesOnlyOnChange() {
    let id = UUID()
    let first = AccountWarning(profileID: id, half: .code, status: .mismatch(b))
    let same = AccountWarning(profileID: id, half: .code, status: .mismatch(b))
    let changed = AccountWarning(profileID: id, half: .code, status: .mismatch(AccountID("c")))
    #expect(first.key == same.key)
    #expect(first.key != changed.key)
  }
}

@Suite struct AccountScanSpeedTests {
  @Test func scansAHalfMegabyteStateFileQuickly() {
    var json = #"{"projects":{"#
    for i in 0..<4000 {
      json += #""/p/\#(i)":{"allowedTools":[],"history":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"},"#
    }
    json += #""/end":{}},"oauthAccount":{"accountUuid":"late"}}"#
    let data = Data(json.utf8)
    let start = Date()
    for _ in 0..<10 { #expect(AccountScan.codeAccount(data) == .account(AccountID("late"))) }
    #expect(Date().timeIntervalSince(start) / 10 < 0.01)
  }
}
