import Foundation
import Testing

@testable import CrabMonCore

@Suite struct DesktopInstancesTests {
  let home = "/Users/u"
  var defaultDir: String { home + "/Library/Application Support/Claude" }

  func args(_ argv: [String]) -> ProcArgs {
    ProcArgs(executablePath: "/Applications/Claude.app/x", argv: argv)
  }

  func profile(_ dir: String?, isDefault: Bool = false) -> Profile {
    Profile(
      name: "p", colorIndex: 0, code: nil,
      desktop: dir.map { DesktopHalf(isDefault: isDefault, dataDir: $0) },
      expectedAccount: nil)
  }

  @Test func defaultInstanceHasNoDataDirFlag() {
    let def = profile(defaultDir, isDefault: true)
    let match = DesktopInstances.match(
      [.init(pid: 10, args: args(["Claude"]))], profiles: [def], defaultDir: defaultDir, home: home)
    #expect(match.byProfile[def.id] == 10)
    #expect(match.unassigned.isEmpty)
  }

  @Test func spellingsOfTheSameDirMatch() {
    let work = profile(home + "/Library/Application Support/Claude-work")
    for spelling in [
      "~/Library/Application Support/Claude-work", home + "/Library/Application Support/Claude-work/",
    ] {
      let match = DesktopInstances.match(
        [.init(pid: 20, args: args(["Claude", "--user-data-dir=" + spelling]))], profiles: [work],
        defaultDir: defaultDir, home: home)
      #expect(match.byProfile[work.id] == 20, "spelling \(spelling)")
    }
  }

  @Test func unknownDirIsUnassignedAndUnreadableArgvMakesTheReaderUnhealthy() {
    let def = profile(defaultDir, isDefault: true)
    let match = DesktopInstances.match(
      [
        .init(pid: 10, args: args(["Claude"])),
        .init(pid: 30, args: args(["Claude", "--user-data-dir=/tmp/x"])),
        .init(pid: 40, args: nil),
      ], profiles: [def], defaultDir: defaultDir, home: home)
    #expect(match.byProfile[def.id] == 10)
    #expect(match.unassigned == [30: "/tmp/x"] || match.unassigned == [30: "/private/tmp/x"])
    #expect(!match.readerHealthy)
  }
}

@Suite struct TerminalScriptTests {
  @Test func nonDefaultExportsTheFirstSpellingQuoted() {
    let code = CodeHalf(isDefault: false, path: "/Users/u/.claude-it's", configDirStrings: ["~/.claude-it's"])
    let script = TerminalScript.contents(for: code, profileName: "Work")
    #expect(script.contains(#"export CLAUDE_CONFIG_DIR='~/.claude-it'\''s'"#))
    #expect(script.hasPrefix("#!/bin/sh\n"))
  }

  @Test func defaultUnsetsTheVariable() {
    let code = CodeHalf(isDefault: true, path: "/Users/u/.claude", configDirStrings: [])
    let script = TerminalScript.contents(for: code, profileName: "Default\n; rm -rf ~")
    #expect(script.contains("unset CLAUDE_CONFIG_DIR"))
    #expect(!script.contains("export CLAUDE_CONFIG_DIR"))
    #expect(!script.contains("\n; rm"))
  }
}

@Suite struct HotkeyTests {
  @Test func displayAndUsability() {
    let hotkey = Hotkey(keyCode: 18, modifiers: Hotkey.control | Hotkey.option, key: "1")
    #expect(hotkey.display == "⌃⌥1")
    #expect(hotkey.isUsable)
    #expect(!Hotkey(keyCode: 18, modifiers: Hotkey.shift, key: "1").isUsable)
  }

  @Test func profilesWithoutAHotkeyStillDecode() throws {
    let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"p","colorIndex":0}"#
    let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
    #expect(profile.hotkey == nil)
  }
}
