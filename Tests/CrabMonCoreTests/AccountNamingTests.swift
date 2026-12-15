import Foundation
import Testing

@testable import CrabMonCore

@Suite struct AccountNamingTests {
  let personal = AccountID("personal-uuid")
  let work = AccountID("work-uuid")

  @Test func anAccountIsNamedAfterTheProfileThatExpectsIt() {
    // The default Code login was switched to the work account by Desktop's built-in Claude Code.
    let rows = [
      AccountNaming.Row(
        name: "Default", choices: [(work, .code), (personal, .desktop)], expected: personal),
      AccountNaming.Row(name: "work", choices: [(work, .both)], expected: work),
    ]
    let labels = AccountNaming.labels(rows, existing: [:])
    #expect(labels[personal.raw] == "Default")
    #expect(labels[work.raw] == "work")
  }

  @Test func twoAccountsNeverShareAName() {
    let rows = [
      AccountNaming.Row(name: "Default", choices: [(personal, .both)], expected: personal),
      AccountNaming.Row(name: "Default", choices: [(work, .both)], expected: work),
    ]
    let labels = AccountNaming.labels(rows, existing: [:])
    #expect(labels[personal.raw] == "Default")
    #expect(labels[work.raw] != "Default")
    #expect(labels[work.raw]?.isEmpty == false)
  }

  @Test func existingNamesStayAndClearedNamesAreDropped() {
    let rows = [AccountNaming.Row(name: "work", choices: [(work, .both)], expected: work)]
    let labels = AccountNaming.labels(rows, existing: [personal.raw: "Mine", "cleared-uuid": "  "])
    #expect(labels[personal.raw] == "Mine")
    #expect(labels["cleared-uuid"] == nil)
    #expect(AccountNaming.cleaned(["a": "", "b": "x"]) == ["b": "x"])
  }
}
