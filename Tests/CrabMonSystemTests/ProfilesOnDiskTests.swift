import CrabMonCore
import Foundation
import Testing

@testable import CrabMonSystem

/// Discovery and the account check over real temporary folder layouts.
@Suite struct ProfilesOnDiskTests {
  let root: String
  let home: String
  let support: String

  init() throws {
    root = NSTemporaryDirectory() + "crab-mon-tests-" + UUID().uuidString
    home = root + "/home"
    support = home + "/Library/Application Support"
    try FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
  }

  func write(_ path: String, _ text: String) throws {
    try FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
  }

  func oauth(_ id: String) -> String { #"{"oauthAccount":{"accountUuid":"\#(id)"}}"# }

  @Test func scannerFindsOnlyDirectoriesAndSkipsStrayFiles() throws {
    try write(home + "/.claude.json", oauth("a"))
    try write(home + "/.claude.json.backup", "{}")
    try write(home + "/.claude/settings.json", "{}")
    try write(home + "/.claude-work/.claude.json", oauth("b"))
    try write(support + "/Claude/config.json", #"{"lastKnownAccountUuid":"a"}"#)
    try write(support + "/Claude-Extra/readme.txt", "x")
    let snapshot = MachineScanner(home: home, desktopSupportDir: support).snapshot(keychainItems: [])
    #expect(snapshot.codeDirs.map(\.path) == [home + "/.claude-work"])
    #expect(snapshot.defaultCodeAccount == .account(AccountID("a")))
    let result = Discovery.propose(snapshot)
    #expect(result.proposals.map(\.name) == ["Default", "work"])
    #expect(result.proposals[0].expected == .agreed(AccountID("a")))
  }

  @Test func driftIsRaisedOnTheNextTickAndUnreadableWritesAreIgnored() throws {
    try write(home + "/.claude-x/.claude.json", oauth("a"))
    let profile = Profile(
      name: "x", colorIndex: 0,
      code: CodeHalf(isDefault: false, path: home + "/.claude-x", configDirStrings: [home + "/.claude-x"]),
      desktop: nil, expectedAccount: AccountID("a"))
    let watcher = AccountWatcher(home: home, keychainExists: { _ in true })
    #expect(watcher.check([profile]).first?.code == .matches)

    try write(home + "/.claude-x/.claude.json", #"{"oauthAccount":{"accountUuid":"#)  // mid-write
    #expect(watcher.check([profile]).first?.code == .matches)

    try write(home + "/.claude-x/.claude.json", oauth("b"))
    #expect(watcher.check([profile]).first?.code == .mismatch(AccountID("b")))

    try FileManager.default.removeItem(atPath: home + "/.claude-x")
    #expect(watcher.check([profile]).first?.code == .missing)
  }

  @Test func keychainItemRemovalIsASignOut() throws {
    try write(home + "/.claude-y/.claude.json", oauth("a"))
    let present = LockedBool(true)
    let profile = Profile(
      name: "y", colorIndex: 0,
      code: CodeHalf(isDefault: false, path: home + "/.claude-y", configDirStrings: [home + "/.claude-y"]),
      desktop: nil, expectedAccount: AccountID("a"))
    let watcher = AccountWatcher(home: home, keychainExists: { _ in present.value })
    let t0 = Date()
    #expect(watcher.check([profile], now: t0).first?.code == .matches)
    present.value = false
    #expect(watcher.check([profile], now: t0.addingTimeInterval(61)).first?.code == .signedOut)
  }

  @Test func storeRoundTripsAndRefusesNewerFiles() throws {
    let store = ProfileStore(directory: URL(fileURLWithPath: root + "/app"))
    #expect(store.load() == .firstRun)
    let file = ProfileFile(
      profiles: [Profile(name: "p", colorIndex: 1, code: nil, desktop: nil, expectedAccount: nil)],
      accountLabels: ["a": "Personal"])
    try store.save(file)
    #expect(store.load() == .loaded(file))
    try write(
      store.url.path,
      #"{"version":99,"profiles":[],"accountLabels":{},"acknowledgedWarnings":[],"usagePolling":[]}"#)
    if case .unusable = store.load() {} else { Issue.record("a newer file must not load") }
  }
}

final class LockedBool: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: Bool
  init(_ value: Bool) { stored = value }
  var value: Bool {
    get { lock.withLock { stored } }
    set { lock.withLock { stored = newValue } }
  }
}
