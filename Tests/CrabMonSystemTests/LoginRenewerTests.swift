import CrabMonCore
import Foundation
import Testing

@testable import CrabMonSystem

@Suite struct LoginRenewerTests {
  /// A stand-in `claude` that records how it was called.
  private func calls(_ code: CodeHalf) throws -> String {
    let home = FileManager.default.temporaryDirectory
      .appendingPathComponent("crab-renew-\(UUID().uuidString)")
    let bin = home.appendingPathComponent(".local/bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let claude = bin.appendingPathComponent("claude")
    let script = """
      #!/bin/sh
      echo "$*|${CLAUDE_CONFIG_DIR-unset}|$(basename "$PWD")" > "$HOME/called"

      """
    try Data(script.utf8).write(to: claude)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: claude.path)
    LoginRenewer.renew(code, home: home.path, directory: bin.path)
    return try String(contentsOf: home.appendingPathComponent("called"), encoding: .utf8)
  }

  private let command = "-p /usage --safe-mode --strict-mcp-config --no-session-persistence"

  @Test func defaultProfileRunsWithoutAConfigDir() throws {
    let code = CodeHalf(isDefault: true, path: "/x/.claude", configDirStrings: [])
    #expect(try calls(code) == "\(command)|unset|bin\n")
  }

  @Test func otherProfilesUseTheirPreferredConfigDirString() throws {
    let code = CodeHalf(isDefault: false, path: "/x/.claude-work", configDirStrings: ["/x/w", "~/w"])
    #expect(try calls(code) == "\(command)|/x/w|bin\n")
  }
}
