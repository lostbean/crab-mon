import CrabMonCore
import Foundation

/// Has Claude Code renew its own expired login by running its `/usage` command (docs/probe-findings.md).
/// The command calls no model and costs no tokens. Claude Code refreshes and stores the token itself;
/// crab-mon never touches the refresh token.
public enum LoginRenewer {
  static let timeout: TimeInterval = 45
  /// No session is saved, and no plugin, hook or MCP server of the user's starts.
  static let arguments = [
    "-p", "/usage", "--safe-mode", "--strict-mcp-config", "--no-session-persistence",
  ]

  static func candidates(home: String) -> [String] {
    [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
  }

  /// `home` and the user name let Claude Code find its config and its Keychain item. PATH includes
  /// the executable's folder, where an npm install keeps node.
  static func environment(for code: CodeHalf, executable: String, home: String) -> [String: String] {
    var environment = [
      "HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(),
      "PATH": (executable as NSString).deletingLastPathComponent + ":/usr/bin:/bin:/usr/sbin:/sbin",
    ]
    if !code.isDefault { environment["CLAUDE_CONFIG_DIR"] = code.configDirStrings.first ?? code.path }
    return environment
  }

  /// Runs in `directory`, crab-mon's own folder, so no project's settings apply. The caller re-reads
  /// the credential to see whether it worked.
  public static func renew(
    _ code: CodeHalf, home: String = NSHomeDirectory(),
    directory: String = SettingsStore.defaultDirectory.path
  ) {
    guard let executable = candidates(home: home).first(where: FileManager.default.isExecutableFile)
    else { return }
    _ = ProcessRunner.run(
      executable, arguments, timeout: timeout,
      environment: environment(for: code, executable: executable, home: home), directory: directory)
  }
}
