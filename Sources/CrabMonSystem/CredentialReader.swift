import CrabMonCore
import Foundation

/// Reads a Claude credential by spawning /usr/bin/security with a 5 s deadline (brief §4, Secrets).
/// Claude Code's items already trust /usr/bin/security, so the read is silent (docs/probe-findings.md).
/// The raw output is parsed for the Claude token and dropped.
public enum CredentialReader {
  public static let securityPath = "/usr/bin/security"

  public static func read(_ item: KeychainItemName) -> Result<OAuthCredential, SourceProblem> {
    let result = ProcessRunner.run(
      securityPath, ["find-generic-password", "-s", item.service, "-w"], timeout: 5)
    switch result.outcome {
    case .exited(0):
      switch OAuthCredential.parse(result.stdout) {
      case .success(let credential): return .success(credential)
      case .failure: return .failure(.contractChanged)
      }
    // security exits 44 when the item does not exist.
    case .exited(44): return .failure(.noToken)
    case .exited(let code) where code == 36 || code == 51 || code == 128: return .failure(.accessDenied)
    case .timedOut: return .failure(.accessDenied)
    case .exited, .signaled, .spawnFailed, .cancelled: return .failure(.accessDenied)
    }
  }
}
