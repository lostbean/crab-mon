import AppKit
import CrabMonCore
import CrabMonSystem
import SwiftUI

/// First run and "Discover profiles…" (brief §5, Profiles and UI): discovery proposes, the user
/// confirms, edits or discards each profile. Mismatched halves and ambiguous pairings are explicit
/// choices; nothing is pinned silently.
@MainActor
final class DiscoveryWindowController {
  private var window: NSWindow?

  func show(model: AppModel) {
    let snapshot = MachineScanner().snapshot()
    let draft = DiscoveryDraft(snapshot: snapshot, existing: model.profiles, labels: model.file.accountLabels)
    let view = DiscoveryView(draft: draft) { [weak self] profiles, labels in
      if let profiles { model.replaceProfiles(profiles, labels: labels) }
      self?.window?.close()
      self?.window = nil
    }
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.title = "crab-mon profiles"
    window.styleMask = [.titled, .closable, .resizable]
    window.setContentSize(NSSize(width: 620, height: 520))
    window.isReleasedWhenClosed = false
    window.center()
    self.window = window
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }
}

@MainActor
final class DiscoveryDraft: ObservableObject {
  struct Row: Identifiable {
    let id = UUID()
    var include = true
    var name: String
    var code: CodeHalf?
    let desktop: DesktopHalf?
    /// Accounts the user can pick as expected, each with where it was seen.
    let choices: [(AccountID, String)]
    var expected: AccountID?
    let pairingCandidates: [CodeHalf]
    var pairedCodePath = ""
  }

  @Published var rows: [Row]
  @Published var labels: [String: String]
  let notSignedIn: [String]
  let orphans: [DiscoverySnapshot.KeychainItem]
  let replacesExisting: Bool

  init(snapshot: DiscoverySnapshot, existing: [Profile], labels existingLabels: [String: String]) {
    let result = Discovery.propose(snapshot)
    func codeAccount(_ half: CodeHalf) -> AccountID? {
      half.isDefault
        ? snapshot.defaultCodeAccount.accountID
        : snapshot.codeDirs.first { $0.path == half.path }?.account.accountID
    }
    func desktopAccount(_ half: DesktopHalf) -> AccountID? {
      snapshot.desktopDirs.first { $0.path == half.dataDir }?.account.accountID
    }
    let rows: [Row] = result.proposals.map { proposal in
      var choices: [(AccountID, String)] = []
      if let code = proposal.code, let id = codeAccount(code) {
        choices.append((id, "the account Claude Code is on"))
      }
      if let desktop = proposal.desktop, let id = desktopAccount(desktop) {
        if let index = choices.firstIndex(where: { $0.0 == id }) {
          choices[index].1 = "the account both halves are on"
        } else {
          choices.append(
            (id, "the account Desktop (\((desktop.dataDir as NSString).lastPathComponent)) is on"))
        }
      }
      let expected: AccountID?
      switch proposal.expected {
      case .agreed(let id): expected = id
      case .choose, .none: expected = nil
      }
      return Row(
        name: proposal.name, code: proposal.code, desktop: proposal.desktop, choices: choices,
        expected: expected,
        pairingCandidates: proposal.pairingCandidates)
    }
    self.rows = rows
    // Name each new account after the profile that agrees on it; an account seen only in a
    // profile whose halves disagree is named after that profile and the half it was seen in.
    var labels = existingLabels
    for row in rows where row.choices.count == 1 {
      let id = row.choices[0].0
      if labels[id.raw] == nil { labels[id.raw] = row.name }
    }
    for row in rows where row.choices.count > 1 {
      for (id, place) in row.choices where labels[id.raw] == nil {
        labels[id.raw] = row.name + (place.contains("Desktop") ? " (Desktop)" : " (Code)")
      }
    }
    self.labels = labels
    notSignedIn = result.notSignedIn
    orphans = result.orphanItems
    replacesExisting = !existing.isEmpty
  }

  var accounts: [AccountID] {
    var seen: Set<AccountID> = []
    return rows.flatMap { $0.choices.map(\.0) }.filter { seen.insert($0).inserted }
  }

  func profiles() -> [Profile] {
    let pairedPaths = Set(rows.filter(\.include).map(\.pairedCodePath).filter { !$0.isEmpty })
    return rows.enumerated().compactMap { index, row in
      guard row.include else { return nil }
      if let code = row.code, row.desktop == nil, pairedPaths.contains(code.path) { return nil }
      let code = row.code ?? row.pairingCandidates.first { $0.path == row.pairedCodePath }
      return Profile(
        name: row.name, colorIndex: index, code: code, desktop: row.desktop,
        expectedAccount: row.expected ?? (row.choices.count == 1 ? row.choices[0].0 : nil))
    }
  }

  func describe(_ row: Row) -> String {
    var parts: [String] = []
    if let code = row.code {
      parts.append(
        code.isDefault
          ? "Claude Code: default (~/.claude)" : "Claude Code: " + (code.configDirStrings.first ?? code.path))
    }
    if let desktop = row.desktop {
      parts.append(
        desktop.isDefault
          ? "Desktop: default instance" : "Desktop: " + (desktop.dataDir as NSString).lastPathComponent)
    }
    return parts.joined(separator: " · ")
  }
}

struct DiscoveryView: View {
  @StateObject var draft: DiscoveryDraft
  let done: ([Profile]?, [String: String]) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(
        draft.rows.isEmpty
          ? "No Claude profiles found." : "crab-mon found these profiles. Confirm, edit or discard each one."
      )
      .font(.headline)
      if draft.replacesExisting {
        Text("Saving replaces your current profiles.").foregroundStyle(.secondary)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach($draft.rows) { $row in
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Toggle("", isOn: $row.include).labelsHidden()
                TextField("Name", text: $row.name).frame(maxWidth: 180)
                Text(draft.describe(row)).foregroundStyle(.secondary).lineLimit(2)
              }
              if row.choices.count > 1 {
                Picker("Expected account", selection: $row.expected) {
                  Text("Choose…").tag(AccountID?.none)
                  ForEach(row.choices, id: \.0) { id, place in
                    Text("\(draft.labels[id.raw] ?? "account") — \(place)").tag(AccountID?.some(id))
                  }
                }
                Text("These halves are on different accounts. Pick the one this profile should be on.")
                  .font(.caption).foregroundStyle(.orange)
              }
              if !row.pairingCandidates.isEmpty {
                Picker("Pair with Claude Code", selection: $row.pairedCodePath) {
                  Text("No Claude Code half").tag("")
                  ForEach(row.pairingCandidates, id: \.path) { half in
                    Text((half.path as NSString).lastPathComponent).tag(half.path)
                  }
                }
              }
            }
            .disabled(false)
            .opacity(row.include ? 1 : 0.5)
          }
          if !draft.accounts.isEmpty {
            Divider()
            Text("Account names (shown instead of IDs)").font(.subheadline)
            ForEach(draft.accounts, id: \.self) { id in
              TextField(
                "Account name",
                text: Binding(get: { draft.labels[id.raw] ?? "" }, set: { draft.labels[id.raw] = $0 })
              )
              .frame(maxWidth: 240)
            }
          }
          if !draft.notSignedIn.isEmpty {
            Divider()
            Text(
              "Found but not signed in: "
                + draft.notSignedIn.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            )
            .font(.caption).foregroundStyle(.secondary)
          }
          if !draft.orphans.isEmpty {
            Text(
              "Keychain items that match no folder: " + draft.orphans.map(\.service).joined(separator: ", ")
            )
            .font(.caption).foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
      }
      HStack {
        Spacer()
        Button("Cancel") { done(nil, draft.labels) }.keyboardShortcut(.cancelAction)
        Button("Save profiles") { done(draft.profiles(), draft.labels) }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(16)
    .frame(minWidth: 560, minHeight: 420)
  }
}
