import CrabMonCore
import CrabMonSystem
import SwiftUI

/// The Projects tab (brief §5, Watched checkouts): one row per checkout with its main
/// worktree's status, expandable to its worktrees and active branches.
struct ProjectsTab: View {
  @ObservedObject var projects: ProjectsModel
  @ObservedObject var model: AppModel
  @State private var editingFolders = false
  @State private var showInactive = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if model.file.watchedFolders.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text("No watched folders").font(.headline)
          Text(
            "Add the folders that hold your git checkouts. crab-mon lists their worktrees and branches, and checks their status when you open this menu."
          )
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          Button("Add folder…", action: projects.addFolder)
        }
      } else {
        if let problem = projects.gitProblem {
          Banner(icon: "exclamationmark.triangle", title: problem.label.capitalized, detail: problem.nextStep)
        }
        HStack {
          Text(summary).font(.caption).foregroundStyle(.secondary)
          Spacer()
          if projects.scanning { ProgressView().controlSize(.mini) }
          Button(editingFolders ? "Done" : "Folders…") { editingFolders.toggle() }
            .buttonStyle(.link).font(.caption)
        }
        if editingFolders { FoldersEditor(projects: projects, model: model) }
        let ordered = projects.orderedCheckouts
        ForEach(ordered.active) { checkout in
          CheckoutRow(projects: projects, checkout: checkout)
        }
        if !ordered.inactive.isEmpty {
          Button {
            showInactive.toggle()
          } label: {
            HStack(spacing: 6) {
              Image(systemName: showInactive ? "chevron.down" : "chevron.right").font(.caption2).frame(
                width: 10)
              Text(
                "\(ordered.inactive.count) checkout\(ordered.inactive.count == 1 ? "" : "s") unchanged for"
                  + " \(model.activeDays) days")
              Spacer()
            }
            .font(.caption).foregroundStyle(.secondary).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          if showInactive {
            ForEach(ordered.inactive) { checkout in
              CheckoutRow(projects: projects, checkout: checkout)
            }
          }
        }
        ForEach(projects.folderProblems.keys.sorted(), id: \.self) { path in
          let problem = projects.folderProblems[path]!
          HStack(alignment: .top) {
            Image(systemName: "questionmark.folder").foregroundStyle(.secondary)
            VStack(alignment: .leading) {
              Text(URL(fileURLWithPath: path).lastPathComponent).fontWeight(.medium)
              Text("\(problem.label): \(problem.nextStep)").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
      }
    }
  }

  private var summary: String {
    let totals = projects.totals
    let count = projects.checkouts.count
    return
      "\(count) checkout\(count == 1 ? "" : "s") · \(totals.worktrees) active worktree\(totals.worktrees == 1 ? "" : "s")"
      + " · \(totals.branches) active branch\(totals.branches == 1 ? "" : "es")"
  }
}

struct CheckoutRow: View {
  @ObservedObject var projects: ProjectsModel
  let checkout: Checkout

  var body: some View {
    let list = projects.lists[checkout.id]
    let worktrees = (list?.worktrees ?? []).filter { !$0.bare }
    let active = projects.activeWorktrees(checkout)
    let branches = projects.activeBranches(checkout)
    let isOpen = projects.expanded.contains(checkout.id)
    let paths = worktrees.map(\.path)
    VStack(alignment: .leading, spacing: 6) {
      Button {
        projects.toggle(checkout)
      } label: {
        let sessions =
          projects.sessionCount(checkout.path, among: paths)
          + worktrees.filter { $0.path != checkout.path }.reduce(0) {
            $0 + projects.sessionCount($1.path, among: paths)
          }
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 10)
            Text(checkout.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if sessions > 0 {
              HStack(spacing: 2) {
                Image(systemName: "sparkle")
                Text("\(sessions)")
              }
              .font(.caption).foregroundStyle(.orange)
              .help("\(sessions) live Claude session\(sessions == 1 ? "" : "s")")
            }
            if checkout.bare {
              Text("bare").font(.caption).foregroundStyle(.secondary)
            } else {
              StatusChip(state: projects.statuses[checkout.path]).fixedSize()
            }
          }
          let detail = [
            counts(worktrees: active.count, branches: branches.count),
            projects.processSummary(checkout),
            projects.lastChange(checkout).map { "changed " + ProjectsFormat.ago($0) } ?? "",
          ].filter { !$0.isEmpty }.joined(separator: " · ")
          if !detail.isEmpty {
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 16)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if let problem = list?.problem {
        Text("\(problem.label): \(problem.nextStep)").font(.caption).foregroundStyle(.secondary)
      }
      if isOpen {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(worktrees, id: \.path) { worktree in
            WorktreeRow(
              projects: projects, checkout: checkout, worktree: worktree,
              sessions: projects.sessionCount(worktree.path, among: paths))
          }
          if !branches.isEmpty {
            Text("Active branches").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(branches.sorted { $0.committed > $1.committed }, id: \.name) { branch in
              HStack {
                Text(branch.name).font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let track = branch.track { Text(track).font(.caption2).foregroundStyle(.secondary) }
                Text(ProjectsFormat.ago(branch.committed)).font(.caption2).foregroundStyle(.secondary)
              }
            }
          }
        }
        .padding(.leading, 16)
      }
    }
    .padding(8)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
  }
}

enum ProjectsFormat {
  /// Coarse ages for lists: minutes, hours, days, months, years.
  static func ago(_ date: Date, now: Date = Date()) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    if minutes < 1 { return "just now" }
    if minutes < 60 { return "\(minutes) min ago" }
    if minutes < 48 * 60 { return "\(minutes / 60) h ago" }
    let days = minutes / 1440
    if days < 60 { return "\(days) d ago" }
    return days < 730 ? "\(days / 30) mo ago" : "\(days / 365) y ago"
  }
}

private func counts(worktrees: Int, branches: Int) -> String {
  var parts: [String] = []
  // The main worktree is always there; count only the extra ones.
  if worktrees > 1 { parts.append("\(worktrees - 1) worktree\(worktrees == 2 ? "" : "s")") }
  if branches > 0 { parts.append("\(branches) branch\(branches == 1 ? "" : "es")") }
  return parts.joined(separator: " · ")
}

struct WorktreeRow: View {
  @ObservedObject var projects: ProjectsModel
  let checkout: Checkout
  let worktree: GitWorktree
  let sessions: Int

  var body: some View {
    HStack(spacing: 6) {
      Text(worktree.branch ?? "detached").font(.caption).fontWeight(
        worktree.path == checkout.path ? .semibold : .regular
      )
      .lineLimit(1).truncationMode(.middle)
      if worktree.prunable {
        Text("missing").font(.caption2).foregroundStyle(.secondary)
          .help("Its folder is gone; `git worktree prune` removes the entry.")
      } else {
        StatusChip(state: projects.statuses[worktree.path])
      }
      Spacer()
      if sessions > 0 { Image(systemName: "sparkle").font(.caption2).foregroundStyle(.orange) }
      if let date = projects.lastChange(worktree, in: checkout) {
        Text(ProjectsFormat.ago(date)).font(.caption2).foregroundStyle(.secondary)
      }
    }
    .help(Redact.path(worktree.path, home: NSHomeDirectory()))
  }
}

struct StatusChip: View {
  let state: ProjectsModel.StatusState?

  var body: some View {
    switch state {
    case nil: EmptyView()
    case .loading: ProgressView().controlSize(.mini)
    case .unknown(let problem):
      Text("unknown").font(.caption2).foregroundStyle(.secondary)
        .help("\(problem.label): \(problem.nextStep)")
    case .known(let status):
      HStack(spacing: 3) {
        if status.isClean {
          Text("clean").foregroundStyle(.green)
        } else {
          Text("\(status.changedPaths) changed").foregroundStyle(.orange)
        }
        if status.ahead > 0 { Text("↑\(status.ahead)") }
        if status.behind > 0 { Text("↓\(status.behind)") }
      }
      .font(.caption2.monospacedDigit())
      .help(detail(status))
    }
  }

  private func detail(_ status: GitStatus) -> String {
    var parts: [String] = []
    if status.staged > 0 { parts.append("\(status.staged) staged") }
    if status.modified > 0 { parts.append("\(status.modified) modified") }
    if status.untracked > 0 { parts.append("\(status.untracked) untracked") }
    if status.conflicted > 0 { parts.append("\(status.conflicted) conflicted") }
    if let upstream = status.upstream { parts.append("tracking \(upstream)") }
    return parts.isEmpty ? "clean" : parts.joined(separator: ", ")
  }
}

struct FoldersEditor: View {
  @ObservedObject var projects: ProjectsModel
  @ObservedObject var model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(model.file.watchedFolders, id: \.path) { folder in
        HStack {
          Text(Redact.path(folder.path, home: NSHomeDirectory())).font(.caption).lineLimit(1).truncationMode(
            .middle)
          Spacer()
          Stepper(
            "depth \(folder.depth)",
            value: Binding(get: { folder.depth }, set: { projects.setDepth(folder, $0) }),
            in: 0...WatchedFolder.maxDepth
          )
          .font(.caption)
          .help(
            "How many folder levels below this one to look for checkouts; 0 means the folder is a checkout.")
          Button {
            projects.remove(folder)
          } label: {
            Image(systemName: "minus.circle")
          }
          .buttonStyle(.borderless)
          .help("Stop watching this folder")
        }
      }
      HStack {
        Button("Add folder…", action: projects.addFolder)
        Button("Find checkouts again", action: projects.findCheckouts)
      }
      .font(.caption)
    }
    .padding(8)
    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
  }
}
