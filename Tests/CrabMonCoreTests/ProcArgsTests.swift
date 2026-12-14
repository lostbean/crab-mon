import Foundation
import Testing

@testable import CrabMonCore

@Suite struct ProcArgsTests {
  /// Builds a KERN_PROCARGS2 buffer: argc (Int32), exec path, NUL padding, argv strings, env strings.
  private func buffer(exec: String, argv: [String], env: [String]) -> [UInt8] {
    var argc = Int32(argv.count)
    var bytes = withUnsafeBytes(of: &argc) { Array($0) }
    bytes += Array(exec.utf8) + [0, 0, 0]
    for s in argv + env { bytes += Array(s.utf8) + [0] }
    return bytes
  }

  @Test func returnsArgvAndNeverEnvironment() throws {
    let raw = buffer(
      exec: "/Applications/Claude.app/Contents/MacOS/Claude",
      argv: [
        "/Applications/Claude.app/Contents/MacOS/Claude",
        "--user-data-dir=/Users/a/Library/Application Support/Claude-work",
      ],
      env: ["SECRET_TOKEN=abc", "HOME=/Users/a"])
    let parsed = try #require(ProcArgs.parse(raw))
    #expect(parsed.executablePath == "/Applications/Claude.app/Contents/MacOS/Claude")
    #expect(parsed.argv.count == 2)
    #expect(parsed.argv[1] == "--user-data-dir=/Users/a/Library/Application Support/Claude-work")
    #expect(!parsed.argv.contains { $0.contains("SECRET_TOKEN") })
  }

  @Test func userDataDirFlagIsReadAsOneArgumentWithSpaces() throws {
    let raw = buffer(
      exec: "/x/Claude", argv: ["/x/Claude", "--user-data-dir=/Users/a/Library/Application Support/C-w"],
      env: [])
    let parsed = try #require(ProcArgs.parse(raw))
    #expect(parsed.flagValue("--user-data-dir") == "/Users/a/Library/Application Support/C-w")
  }

  @Test func missingFlagIsNil() throws {
    let parsed = try #require(ProcArgs.parse(buffer(exec: "/x/Claude", argv: ["/x/Claude"], env: [])))
    #expect(parsed.flagValue("--user-data-dir") == nil)
  }

  @Test func truncatedBufferIsRejectedNotCrashed() {
    #expect(ProcArgs.parse([1, 0]) == nil)
    #expect(ProcArgs.parse([]) == nil)
    var argc = Int32(5)
    let bytes = withUnsafeBytes(of: &argc) { Array($0) } + Array("/x".utf8) + [0, 0] + Array("a".utf8) + [0]
    #expect(ProcArgs.parse(bytes) == nil)
  }
}
