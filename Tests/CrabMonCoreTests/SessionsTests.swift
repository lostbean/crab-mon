import Foundation
import Testing

@testable import CrabMonCore

@Suite struct SessionsTests {
  let home = "/Users/u"
  let start = Date(timeIntervalSince1970: 1_797_168_512)  // Sun Dec 13 13:28:32 2026 UTC

  func record(_ pid: Int32, entry: String = "cli", start: Date? = nil) -> SessionRecord {
    let text = SessionRecord.procStartString(start ?? self.start)
    return try! SessionRecord.parse(
      Data(
        #"{"pid":\#(pid),"procStart":"\#(text)","entrypoint":"\#(entry)","cwd":"/w","peerToken":"SECRET"}"#
          .utf8)
    ).get()
  }

  func process(_ pid: Int32, parent: Int32 = 1, exe: String? = nil, argv: [String] = []) -> ProcessEntry {
    ProcessEntry(pid: pid, parentPID: parent, startTime: start, executablePath: exe, argv: argv)
  }

  @Test func procStartIsUTCCtime() {
    #expect(SessionRecord.procStartString(start) == "Sun Dec 13 13:28:32 2026")
  }

  @Test func parsingKeepsNoTokens() {
    let parsed = record(5)
    #expect(!String(describing: parsed).contains("SECRET"))
    #expect(SessionRecord.parse(Data("{}".utf8)) == .failure(.missingFields))
  }

  @Test func reusedPIDIsNotAlive() {
    #expect(record(5).isAlive(startTime: start))
    #expect(!record(5).isAlive(startTime: start.addingTimeInterval(60)))
    #expect(!record(5).isAlive(startTime: nil))
  }

  @Test func mapsCLIAndEmbeddedSessionsAndCountsUnmapped() {
    let work = Profile(
      name: "work", colorIndex: 0,
      code: CodeHalf(isDefault: false, path: home + "/.claude-dash", configDirStrings: []),
      desktop: DesktopHalf(isDefault: false, dataDir: "/d/Claude-work"), expectedAccount: nil)
    let def = Profile(
      name: "Default", colorIndex: 1,
      code: CodeHalf(isDefault: true, path: home + "/.claude", configDirStrings: []),
      desktop: nil, expectedAccount: nil)
    let processes = [
      process(100, exe: "/Applications/Claude.app/Contents/MacOS/Claude"),
      process(110, parent: 100, exe: "/x/Claude-work/claude-code-fixed/a/claude.app/Contents/MacOS/claude"),
      process(200, exe: "/Users/u/.local/share/claude/versions/2.1", argv: ["claude"]),
      process(300, exe: "/Users/u/.local/share/claude/versions/2.1", argv: ["claude"]),
      process(301, parent: 300, exe: "/Users/u/.local/share/claude/versions/2.1", argv: ["claude"]),
      process(
        400, exe: "/opt/homebrew/bin/node",
        argv: ["node", "/lib/node_modules/@anthropic-ai/claude-code/cli.js"]),
      // npm releases from late 2026 ship a native binary inside the package.
      process(
        500, exe: "/p/node_modules/@anthropic-ai/claude-code/bin/claude.exe",
        argv: ["/p/node_modules/.bin/claude", "mcp"]),
    ]
    let map = SessionMap.build(
      recordsByConfigDir: [
        home + "/.claude": [record(110, entry: "claude-desktop")], home + "/.claude-dash": [record(200)],
      ],
      processes: processes, profiles: [work, def], home: home, desktopMains: [work.id: 100])
    #expect(map.sessions.map(\.pid) == [110, 200])
    #expect(map.sessions.allSatisfy { $0.profileID == work.id })
    #expect(map.count(for: def.id) == 0)
    #expect(map.unmapped == ["Claude Code (native)": 1, "Claude Code (npm)": 2])
  }
}
