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

  @Test func keychainItemRemovalWarnsOnTheNextTickWhenTheKeychainFileChanges() throws {
    try write(home + "/.claude-z/.claude.json", oauth("a"))
    let keychainFile = home + "/Library/Keychains/login.keychain-db"
    try write(keychainFile, "with item")
    let present = LockedBool(true)
    let asked = LockedInt(0)
    let profile = Profile(
      name: "z", colorIndex: 0,
      code: CodeHalf(isDefault: false, path: home + "/.claude-z", configDirStrings: [home + "/.claude-z"]),
      desktop: nil, expectedAccount: AccountID("a"))
    let watcher = AccountWatcher(
      home: home,
      keychainExists: { _ in
        asked.value += 1
        return present.value
      })
    let t0 = Date()
    #expect(watcher.check([profile], now: t0).first?.code == .matches)
    #expect(watcher.check([profile], now: t0.addingTimeInterval(5)).first?.code == .matches)
    #expect(asked.value == 1)  // an unchanged keychain file asks nothing

    present.value = false
    try write(keychainFile, "item deleted")
    #expect(watcher.check([profile], now: t0.addingTimeInterval(10)).first?.code == .signedOut)
    #expect(asked.value == 2)
  }

  @Test func terminalAppIsUnsetInOlderFilesAndKeptOnceChosen() throws {
    let older = #"{"version":4,"profiles":[],"notifyWarnings":true}"#
    guard case .success(var file) = SettingsFile.decode(Data(older.utf8)) else {
      Issue.record("a version 4 file without the terminal app must load")
      return
    }
    #expect(file.terminalApp == nil)
    #expect(file.notifyWarnings)

    file.terminalApp = "net.kovidgoyal.kitty"
    let store = SettingsStore(directory: URL(fileURLWithPath: root + "/terminal"))
    try store.save(file)
    #expect(store.load() == .loaded(file))
  }

  @Test func storeRoundTripsAndRefusesNewerFiles() throws {
    let store = SettingsStore(directory: URL(fileURLWithPath: root + "/app"))
    #expect(store.load() == .firstRun)
    let file = SettingsFile(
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

@Suite struct SettingsMigrationTests {
  let dir = URL(fileURLWithPath: NSTemporaryDirectory() + "crab-mon-settings-" + UUID().uuidString)

  @Test func versionOneProfilesFileMigratesWithABackup() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let v1 =
      #"{"version":1,"profiles":[],"accountLabels":{"a":"Personal"},"acknowledgedWarnings":[],"usagePolling":["a"]}"#
    try Data(v1.utf8).write(to: dir.appendingPathComponent("profiles.json"))
    let store = SettingsStore(directory: dir)
    guard case .loaded(let file) = store.load() else {
      Issue.record("v1 must load")
      return
    }
    #expect(file.version == SettingsFile.currentVersion)
    #expect(file.accountLabels == ["a": "Personal"])
    #expect(file.usagePolling == ["a"])
    #expect(file.idlePollMinutes == 30)
    #expect(FileManager.default.fileExists(atPath: store.url.path))
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("profiles.json").path))
    let backups = try FileManager.default.contentsOfDirectory(
      atPath: dir.appendingPathComponent("backups").path)
    #expect(backups.count == 1 && backups[0].hasPrefix("profiles.json.v1."))
    #expect(store.load() == .loaded(file))
  }

  @Test func versionThreeGetsTheReleaseSwitchesOff() throws {
    let v3 = #"{"version":3,"profiles":[],"watchedFolders":[],"activeDays":7,"showWorkItem":true}"#
    guard case .success(let file) = SettingsFile.decode(Data(v3.utf8)) else {
      Issue.record("v3 must decode")
      return
    }
    #expect(file.version == 4)
    #expect(!file.notifyWarnings && !file.checkForUpdates && !file.notchOfferDismissed)
    #expect(!file.renewLogins)
  }

  @Test func droppedItemSwitchesAreReadPastAndNotWrittenBack() throws {
    let v4 = #"{"version":4,"profiles":[],"showWorkItem":false,"mergeItems":true,"notifyWarnings":true}"#
    guard case .success(let file) = SettingsFile.decode(Data(v4.utf8)) else {
      Issue.record("a v4 file with the dropped switches must decode")
      return
    }
    #expect(file.notifyWarnings)
    let written = String(decoding: try JSONEncoder().encode(file), as: UTF8.self)
    #expect(!written.contains("showWorkItem") && !written.contains("mergeItems"))
  }

  @Test func newerFileIsLeftByteForByte() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let newer = Data(#"{"version":9,"somethingNew":true}"#.utf8)
    let store = SettingsStore(directory: dir)
    try newer.write(to: store.url)
    if case .unusable = store.load() {} else { Issue.record("a newer file must be refused") }
    #expect(try Data(contentsOf: store.url) == newer)
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("backups").path))
  }

  @Test func garbageIsRefusedNotCrashed() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let store = SettingsStore(directory: dir)
    for junk in ["", "[]", "{\"version\":\"two\"}", "{\"version\":2,\"profiles\":7}"] {
      try Data(junk.utf8).write(to: store.url)
      if case .unusable = store.load() {} else { Issue.record("junk must be refused: \(junk)") }
    }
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

final class LockedInt: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: Int
  init(_ value: Int) { stored = value }
  var value: Int {
    get { lock.withLock { stored } }
    set { lock.withLock { stored = newValue } }
  }
}
