import CrabMonCore
import Foundation
import Testing

@testable import CrabMonSystem

/// A stub transport standing in for the endpoint in tests (temporary substitute: tests only).
final class StubProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var status = 200
  nonisolated(unsafe) static var body = Data()
  nonisolated(unsafe) static var lastRequest: URLRequest?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.lastRequest = request
    let response = HTTPURLResponse(
      url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Self.body)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private func failureOf(_ result: Result<UsageReading, SourceProblem>) -> SourceProblem? {
  if case .failure(let problem) = result { return problem }
  return nil
}

@Suite(.serialized) struct UsageClientTests {
  let client = UsageClient(protocolClasses: [StubProtocol.self])
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  var credential: OAuthCredential {
    try! OAuthCredential.parse(
      Data(#"{"claudeAiOauth":{"accessToken":"t","expiresAt":1800003600000}}"#.utf8)
    ).get()
  }

  @Test func decodesASuccessfulReadingAndSendsTheExpectedHeaders() async throws {
    StubProtocol.status = 200
    StubProtocol.body = Data(#"{"seven_day":{"utilization":33,"resets_at":null}}"#.utf8)
    let reading = try await client.fetch(credential, now: now).get()
    #expect(reading.weekly?.percent == 33)
    let request = try #require(StubProtocol.lastRequest)
    #expect(request.url?.host == "api.anthropic.com")
    #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
  }

  @Test func mapsStatusCodes() async {
    for (status, problem) in [
      (401, SourceProblem.tokenExpired), (403, .notAvailableForPlan), (429, .rateLimited), (502, .transient),
    ] {
      StubProtocol.status = status
      StubProtocol.body = Data()
      #expect(failureOf(await client.fetch(credential, now: now)) == problem)
    }
  }

  @Test func htmlOn200IsAContractIssueNotACrash() async {
    StubProtocol.status = 200
    StubProtocol.body = Data("<html>captive portal</html>".utf8)
    #expect(failureOf(await client.fetch(credential, now: now)) == .contractChanged)
  }

  @Test func expiredTokenIsNotSent() async {
    StubProtocol.lastRequest = nil
    let expired = try! OAuthCredential.parse(
      Data(#"{"claudeAiOauth":{"accessToken":"t","expiresAt":1700000000000}}"#.utf8)
    ).get()
    #expect(failureOf(await client.fetch(expired, now: now)) == .tokenExpired)
    #expect(StubProtocol.lastRequest == nil)
  }
}
