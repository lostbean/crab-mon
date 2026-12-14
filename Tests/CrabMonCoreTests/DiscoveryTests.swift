import Foundation
import Testing

@testable import CrabMonCore

/// Genericity fixtures (brief §4, Exams): discovery on layouts other than the author's.
@Suite struct DiscoveryTests {
  let home = "/Users/u"
  let support = "/Users/u/Library/Application Support"
  let a = AccountID("acct-a")
  let b = AccountID("acct-b")

  func snapshot(
    defaultCode: AccountObservation = .missing, codeDirs: [DiscoverySnapshot.CodeDir] = [],
    desktops: [DiscoverySnapshot.DesktopDir] = [], items: [String] = []
  ) -> DiscoverySnapshot {
    DiscoverySnapshot(
      home: home, defaultCodeAccount: defaultCode, codeDirs: codeDirs, desktopSupportDir: support,
      desktopDirs: desktops,
      keychainItems: items.enumerated().map {
        .init(service: $1, modified: Date(timeIntervalSince1970: Double($0)))
      })
  }

  @Test func cleanMachineProposesExactlyOneProfile() {
    let result = Discovery.propose(
      snapshot(
        defaultCode: .account(a), desktops: [.init(path: support + "/Claude", account: .account(a))],
        items: ["Claude Code-credentials"]))
    #expect(result.proposals.count == 1)
    #expect(result.proposals[0].name == "Default")
    #expect(result.proposals[0].code?.isDefault == true)
    #expect(result.proposals[0].desktop?.isDefault == true)
    #expect(result.proposals[0].expected == .agreed(a))
  }

  @Test func strayClaudeStateFileDoesNotAddAProfile() {
    // `.claude` is the default profile's dir and is never listed as a candidate; a signed-out
    // non-default dir is "found, not signed in", not a profile.
    let result = Discovery.propose(
      snapshot(
        defaultCode: .account(a), codeDirs: [.init(path: home + "/.claude-old", account: .signedOut)],
        items: ["Claude Code-credentials"]))
    #expect(result.proposals.count == 1)
    #expect(result.notSignedIn == [home + "/.claude-old"])
  }

  @Test func mismatchedDefaultHalvesAreNotPinned() {
    let result = Discovery.propose(
      snapshot(
        defaultCode: .account(a), desktops: [.init(path: support + "/Claude", account: .account(b))],
        items: ["Claude Code-credentials"]))
    #expect(result.proposals[0].expected == .choose([a, b]))
  }

  @Test func codeOnlyAndDesktopOnlyAreOneSidedProfiles() {
    let codeOnly = Discovery.propose(
      snapshot(defaultCode: .account(a), items: ["Claude Code-credentials"]))
    #expect(codeOnly.proposals.count == 1)
    #expect(codeOnly.proposals[0].desktop == nil)

    let desktopOnly = Discovery.propose(
      snapshot(desktops: [.init(path: support + "/Claude", account: .account(b))]))
    #expect(desktopOnly.proposals.count == 1)
    #expect(desktopOnly.proposals[0].code == nil)
    #expect(desktopOnly.proposals[0].expected == .agreed(b))
  }

  @Test func apiKeyDirWithNoOAuthIsNotSignedInAndRaisesNothing() {
    let result = Discovery.propose(
      snapshot(codeDirs: [.init(path: home + "/.claude-api", account: .signedOut)]))
    #expect(result.proposals.isEmpty)
    #expect(result.notSignedIn == [home + "/.claude-api"])
  }

  @Test func pairsANonDefaultDesktopWithTheOnlyCodeDirOnItsAccount() {
    let dash = home + "/.claude-dash"
    let result = Discovery.propose(
      snapshot(
        defaultCode: .account(a),
        codeDirs: [.init(path: dash, account: .account(a))],
        desktops: [
          .init(path: support + "/Claude", account: .account(b)),
          .init(path: support + "/Claude-work", account: .account(a)),
        ],
        items: ["Claude Code-credentials", KeychainItemName.forConfigDir(dash).service]))
    let work = result.proposals.first { $0.name == "work" }
    #expect(work?.code?.path == dash)
    #expect(work?.expected == .agreed(a))
    #expect(result.proposals.count == 2)
  }

  @Test func ambiguousPairingIsLeftToTheUser() {
    let x = home + "/.claude-x"
    let y = home + "/.claude-y"
    let result = Discovery.propose(
      snapshot(
        codeDirs: [.init(path: x, account: .account(a)), .init(path: y, account: .account(a))],
        desktops: [.init(path: support + "/Claude-work", account: .account(a))]))
    let work = result.proposals.first { $0.name == "work" }
    #expect(work?.code == nil)
    #expect(work?.pairingCandidates.map(\.path) == [x, y])
    #expect(result.proposals.count == 3)
  }

  @Test func prefersTheMostRecentlyModifiedSpellingAndListsOrphans() {
    let dir = home + "/.claude-os"
    let tilde = KeychainItemName.forConfigDir("~/.claude-os").service
    let absolute = KeychainItemName.forConfigDir(dir).service
    // items are dated by index: absolute (0) is older than tilde (1)
    let result = Discovery.propose(
      snapshot(
        codeDirs: [.init(path: dir, account: .account(b))],
        items: [absolute, tilde, "Claude Code-credentials-deadbeef", "Claude Code-credentials-overflow-a"]))
    #expect(result.proposals[0].code?.configDirStrings.first == "~/.claude-os")
    #expect(result.proposals[0].code?.keychainItem.service == tilde)
    #expect(result.orphanItems.map(\.service) == ["Claude Code-credentials-deadbeef"])
  }
}
