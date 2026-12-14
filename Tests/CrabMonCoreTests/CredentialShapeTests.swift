import Foundation
import Testing

@testable import CrabMonCore

@Suite struct CredentialShapeTests {
  @Test func reportsKeyPathsAndExpiryButNoValues() throws {
    let json =
      #"{"claudeAiOauth":{"accessToken":"sk-SECRET","refreshToken":"rt-SECRET","expiresAt":1765630800000,"scopes":["a"]}}"#
    let shape = try #require(CredentialShape.inspect(Data(json.utf8)))
    #expect(
      shape.keyPaths == [
        "claudeAiOauth", "claudeAiOauth.accessToken", "claudeAiOauth.expiresAt", "claudeAiOauth.refreshToken",
        "claudeAiOauth.scopes",
      ])
    #expect(shape.expiresAt == Date(timeIntervalSince1970: 1_765_630_800))
    #expect(!String(describing: shape).contains("SECRET"))
  }

  @Test func expiryComesFromTheClaudeTokenNotFromOtherEntries() throws {
    let json = #"{"claudeAiOauth":{"expiresAt":1765630800000},"mcpOAuth":{"x":{"expiresAt":1999999999000}}}"#
    let shape = try #require(CredentialShape.inspect(Data(json.utf8)))
    #expect(shape.expiresAt == Date(timeIntervalSince1970: 1_765_630_800))
  }

  @Test func nonJSONIsReportedByLengthOnly() throws {
    let shape = try #require(CredentialShape.inspect(Data("not json SECRET".utf8)))
    #expect(shape.isJSON == false)
    #expect(shape.byteCount == 15)
    #expect(shape.keyPaths.isEmpty)
  }
}
