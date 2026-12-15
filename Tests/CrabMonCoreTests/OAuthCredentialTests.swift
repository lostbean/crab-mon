import Foundation
import Testing

@testable import CrabMonCore

@Suite struct OAuthCredentialTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func extractsTokenExpiryAndAccount() throws {
    let json = #"{"claudeAiOauth":{"accessToken":"tok-123","expiresAt":1800003600000,"accountUuid":"acc-1"}}"#
    let credential = try OAuthCredential.parse(Data(json.utf8)).get()
    #expect(credential.isValid(at: now))
    #expect(credential.accountID == "acc-1")
    #expect(credential.authorizationHeader == "Bearer tok-123")
  }

  @Test func descriptionNeverShowsTheToken() throws {
    let json = #"{"claudeAiOauth":{"accessToken":"tok-SECRET","expiresAt":1800003600000}}"#
    let credential = try OAuthCredential.parse(Data(json.utf8)).get()
    #expect(!String(describing: credential).contains("SECRET"))
    #expect(!String(reflecting: credential).contains("SECRET"))
  }

  @Test func expiredTokenIsNotValid() throws {
    let json = #"{"claudeAiOauth":{"accessToken":"t","expiresAt":1799999000000}}"#
    #expect(try OAuthCredential.parse(Data(json.utf8)).get().isValid(at: now) == false)
  }

  @Test func missingTokenIsAContractIssue() {
    #expect(throws: OAuthCredential.ParseIssue.noClaudeToken) {
      try OAuthCredential.parse(Data(#"{"mcpOAuth":{}}"#.utf8)).get()
    }
    #expect(throws: OAuthCredential.ParseIssue.notJSON) { try OAuthCredential.parse(Data("x".utf8)).get() }
  }
}

@Suite struct CredentialAccountTests {
  @Test func aLoginOnAnotherAccountIsNamedAsSuch() throws {
    let blob = #"{"claudeAiOauth":{"accessToken":"t","accountUuid":"work-uuid"}}"#
    let credential = try OAuthCredential.parse(Data(blob.utf8)).get()
    #expect(credential.problem(forAccount: "work-uuid") == nil)
    #expect(credential.problem(forAccount: "personal-uuid") == .loginOnOtherAccount)
    #expect(!SourceProblem.loginOnOtherAccount.nextStep.contains("Sign in"))
  }
}
