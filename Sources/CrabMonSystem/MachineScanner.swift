import CrabMonCore
import Foundation

/// Builds the discovery snapshot from the real file system and Keychain (brief §5, Profiles).
/// Reads only directory listings, the account ID in each state file, and Keychain item names.
public struct MachineScanner: Sendable {
  public let home: String
  public let desktopSupportDir: String

  public init(
    home: String = NSHomeDirectory(),
    desktopSupportDir: String = NSHomeDirectory() + "/Library/Application Support"
  ) {
    self.home = home
    self.desktopSupportDir = desktopSupportDir
  }

  public func snapshot(keychainItems: [DiscoverySnapshot.KeychainItem]? = nil) -> DiscoverySnapshot {
    let codeDirs = directories(in: home) { $0.hasPrefix(".claude") && $0 != ".claude" }
      .map { path in
        DiscoverySnapshot.CodeDir(
          path: path, resolvedPath: resolved(path), account: Self.codeAccount(at: path + "/.claude.json"))
      }
    let desktopDirs = directories(in: desktopSupportDir) { $0 == "Claude" || $0.hasPrefix("Claude-") }
      .map { DiscoverySnapshot.DesktopDir(path: $0, account: Self.desktopAccount(at: $0 + "/config.json")) }
    let items =
      keychainItems
      ?? KeychainCatalog.claudeItems().map { .init(service: $0.service, modified: $0.modified) }
    return DiscoverySnapshot(
      home: home, defaultCodeAccount: Self.codeAccount(at: home + "/.claude.json"), codeDirs: codeDirs,
      desktopSupportDir: desktopSupportDir, desktopDirs: desktopDirs, keychainItems: items)
  }

  public static func codeAccount(at path: String) -> AccountObservation {
    guard let data = FileManager.default.contents(atPath: path) else { return .missing }
    return AccountScan.codeAccount(data)
  }

  public static func desktopAccount(at path: String) -> AccountObservation {
    guard let data = FileManager.default.contents(atPath: path) else { return .missing }
    return AccountScan.desktopAccount(data)
  }

  /// Real directories (symlinks to directories included) directly inside `parent` whose name passes.
  func directories(in parent: String, where accept: (String) -> Bool) -> [String] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent) else { return [] }
    return names.filter(accept).sorted().compactMap { name in
      let path = parent + "/" + name
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
        return nil
      }
      return path
    }
  }

  func resolved(_ path: String) -> String? {
    let real = (path as NSString).resolvingSymlinksInPath
    return real == path ? nil : real
  }
}
