import CrabMonCore
import Foundation

/// Fetches one account's usage from the usage endpoint (brief §4, Usage source).
/// The host allowlist is compiled in; redirects are refused; nothing is cached or stored.
public struct UsageClient: Sendable {
  public static let allowedHosts: Set<String> = ["api.anthropic.com"]
  public static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

  private let session: URLSession

  public init(protocolClasses: [AnyClass]? = nil) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    configuration.timeoutIntervalForResource = 15
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    if let protocolClasses { configuration.protocolClasses = protocolClasses }
    session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
  }

  public func fetch(_ credential: OAuthCredential, now: Date = Date()) async -> Result<
    UsageReading, SourceProblem
  > {
    guard credential.isValid(at: now) else { return .failure(.tokenExpired) }
    guard let host = Self.endpoint.host, Self.allowedHosts.contains(host) else {
      return .failure(.contractChanged)
    }
    var request = URLRequest(url: Self.endpoint)
    request.httpMethod = "GET"
    request.setValue(credential.authorizationHeader, forHTTPHeaderField: "Authorization")
    request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("crab-mon/\(CrabMonCore.version)", forHTTPHeaderField: "User-Agent")
    do {
      let (data, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse else { return .failure(.transient) }
      if let problem = SourceProblem.forHTTPStatus(http.statusCode) { return .failure(problem) }
      switch UsageReading.decode(data, fetchedAt: now) {
      case .success(let reading): return .success(reading)
      case .failure: return .failure(.contractChanged)
      }
    } catch let error as URLError {
      switch error.code {
      case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return .failure(.offline)
      case .timedOut: return .failure(.timedOut)
      default: return .failure(.transient)
      }
    } catch {
      return .failure(.transient)
    }
  }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? { nil }
}
