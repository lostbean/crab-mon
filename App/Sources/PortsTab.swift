import AppKit
import CrabMonCore
import SwiftUI

/// The Ports tab (brief §5, Processes and ports): the user's listening TCP ports, read when the
/// tab opens or on Refresh, grouped by watched worktree and then by process.
struct PortsTab: View {
  @ObservedObject var projects: ProjectsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(summary).font(.caption).foregroundStyle(.secondary)
        Spacer()
        if projects.portsLoading { ProgressView().controlSize(.mini) }
      }
      if projects.portsAt != nil && projects.portGroups.isEmpty {
        Text("No listening ports.").foregroundStyle(.secondary)
      }
      ForEach(projects.portGroups) { group in
        VStack(alignment: .leading, spacing: 6) {
          Text(group.worktree.map { projects.label(worktree: $0) } ?? "Outside watched checkouts")
            .fontWeight(.semibold)
          ForEach(group.processes.filter { !$0.fixed.isEmpty }) { process in
            ProcessPortsRow(process: process)
          }
          let onlyDynamic = group.processes.filter(\.fixed.isEmpty)
          if !onlyDynamic.isEmpty {
            Text(dynamicLine(onlyDynamic)).font(.caption).foregroundStyle(.secondary)
              .help(
                onlyDynamic.map { "\($0.name) \(String($0.pid)): \(String($0.dynamicCount))" }.joined(
                  separator: "\n"))
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
      }
    }
    .onAppear(perform: projects.refreshPorts)
  }

  /// "claude ×2, postgres · 3 dynamic ports"
  private func dynamicLine(_ processes: [PortGroup.ProcessPorts]) -> String {
    let names = Dictionary(grouping: processes, by: \.name).sorted { $0.key < $1.key }
      .map { $0.value.count > 1 ? "\($0.key) ×\(String($0.value.count))" : $0.key }
    let ports = processes.reduce(0) { $0 + $1.dynamicCount }
    return names.joined(separator: ", ") + " · \(String(ports)) dynamic port\(ports == 1 ? "" : "s")"
  }

  private var summary: String {
    let processes = projects.portGroups.reduce(0) { $0 + $1.processes.count }
    let ports = projects.portGroups.reduce(0) { sum, group in
      sum + group.processes.reduce(0) { $0 + $1.fixed.count + $1.dynamicCount }
    }
    guard let at = projects.portsAt else { return "Reading ports…" }
    return
      "\(ports) port\(ports == 1 ? "" : "s") in \(processes) process\(processes == 1 ? "" : "es") · read "
      + ProjectsFormat.ago(at)
  }
}

struct ProcessPortsRow: View {
  let process: PortGroup.ProcessPorts

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(process.name).font(.callout).lineLimit(1).frame(minWidth: 70, alignment: .leading)
      Text(String(process.pid)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
      Spacer(minLength: 4)
      PortChips(process: process)
    }
  }
}

/// Fixed ports as chips that open `http://localhost:<port>`; ports in the dynamic range as a count.
struct PortChips: View {
  let process: PortGroup.ProcessPorts
  static let shown = 6

  var body: some View {
    HStack(spacing: 4) {
      ForEach(process.fixed.prefix(Self.shown), id: \.port) { listener in
        Button {
          if let url = URL(string: "http://localhost:\(listener.port)") { NSWorkspace.shared.open(url) }
        } label: {
          HStack(spacing: 2) {
            if !listener.isLoopback { Image(systemName: "globe").font(.caption2) }
            Text(":" + String(listener.port)).font(.caption.monospacedDigit())
          }
          .padding(.horizontal, 5)
          .padding(.vertical, 1)
          .background(Capsule().fill(Color.accentColor.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .help(
          (listener.isLoopback ? "Only this Mac" : "Reachable from other machines (\(listener.address))")
            + " · click to open http://localhost:\(listener.port)")
      }
      let hidden = max(process.fixed.count - Self.shown, 0)
      if hidden > 0 {
        Text("+" + String(hidden)).font(.caption).foregroundStyle(.secondary)
          .help(process.fixed.dropFirst(Self.shown).map { ":\($0.port)" }.joined(separator: " "))
      }
      if process.dynamicCount > 0 {
        Text("+" + String(process.dynamicCount) + " dynamic").font(.caption).foregroundStyle(.secondary)
          .help("Ports in the system-assigned range 49152–65535")
      }
    }
  }
}
