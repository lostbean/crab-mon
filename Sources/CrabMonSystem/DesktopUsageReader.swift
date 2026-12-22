import CrabMonCore
import Foundation

/// Reads the usage figures Claude Desktop saves for itself: no token and no request.
public enum DesktopUsageReader {
  static func file(in dataDir: String) -> String { dataDir + "/plan-usage-history.json" }

  /// - Parameters:
  ///   - dataDirs: the Desktop data dirs signed in to `account`.
  ///   - stateFiles: Code state files, searched for the account's organization.
  public static func latest(
    account: AccountID, dataDirs: [String], stateFiles: [String], now: Date = Date()
  ) -> UsageReading? {
    guard !dataDirs.isEmpty else { return nil }
    let files = FileManager.default
    let organization = stateFiles.lazy.compactMap { path in
      files.contents(atPath: path).flatMap { AccountScan.codeOrganization($0, of: account) }
    }.first
    return dataDirs.compactMap { dir in
      files.contents(atPath: file(in: dir)).flatMap {
        DesktopUsageHistory.latest($0, organization: organization, now: now)
      }
    }.max { $0.fetchedAt < $1.fetchedAt }
  }
}
