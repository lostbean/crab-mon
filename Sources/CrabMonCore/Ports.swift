import Foundation

/// A listening TCP socket (brief §5, Processes and ports).
public struct Listener: Equatable, Hashable, Sendable {
  public let pid: Int32
  public let port: Int
  public let address: String
  public let isIPv6: Bool

  public init(pid: Int32, port: Int, address: String, isIPv6: Bool) {
    self.pid = pid
    self.port = port
    self.address = address
    self.isIPv6 = isIPv6
  }

  /// Only reachable from this Mac.
  public var isLoopback: Bool { address == "127.0.0.1" || address == "::1" || address.hasPrefix("127.") }
}

/// The groups the brief names for processes inside watched checkouts.
public enum ProcessKind: String, CaseIterable, Sendable {
  case claude
  case node
  case beam = "beam.smp"
  case other

  /// From the executable's basename and argv: Claude Code runs as a native `claude` binary or as
  /// node running the claude-code package; BEAM as `beam.smp`. The native install names its binary
  /// after the version, so argv[0] is checked as well as the executable.
  public static func classify(executable: String?, argv: [String]) -> ProcessKind {
    func basename(_ path: String?) -> String { path?.split(separator: "/").last.map(String.init) ?? "" }
    let exe = basename(executable ?? argv.first)
    if exe == "claude" || basename(argv.first) == "claude" { return .claude }
    if exe == "node" {
      let script = argv.dropFirst().first { !$0.hasPrefix("-") } ?? ""
      if script.hasSuffix("/claude") || script.contains("@anthropic-ai/claude-code") { return .claude }
      return .node
    }
    if exe == "beam.smp" { return .beam }
    return .other
  }
}

/// Processes and listeners tied to watched worktrees by cwd.
public struct WorkProcesses: Equatable, Sendable {
  public struct Entry: Equatable, Sendable {
    public let pid: Int32
    public let name: String
    public let kind: ProcessKind
    public let cwd: String?
    /// The worktree that holds the cwd, if any.
    public let worktree: String?

    public init(pid: Int32, name: String, kind: ProcessKind, cwd: String?, worktree: String?) {
      self.pid = pid
      self.name = name
      self.kind = kind
      self.cwd = cwd
      self.worktree = worktree
    }
  }

  public var processes: [Entry] = []
  public var listeners: [Listener] = []

  public init(processes: [Entry] = [], listeners: [Listener] = []) {
    self.processes = processes
    self.listeners = listeners
  }

  /// Process counts by kind, for one worktree or (nil) for every worktree.
  public func counts(in worktrees: Set<String>? = nil) -> [ProcessKind: Int] {
    var result: [ProcessKind: Int] = [:]
    for entry in processes {
      guard let worktree = entry.worktree, worktrees.map({ $0.contains(worktree) }) ?? true else { continue }
      result[entry.kind, default: 0] += 1
    }
    return result
  }

  public var inWorktrees: Int { processes.filter { $0.worktree != nil }.count }

  public func entry(_ pid: Int32) -> Entry? { processes.first { $0.pid == pid } }

  /// One row per port: dual-stack listeners on both families of one port and pid fold into one.
  public var ports: [Listener] {
    var seen: Set<String> = []
    return listeners.sorted { ($0.port, $0.pid, $0.isIPv6 ? 1 : 0) < ($1.port, $1.pid, $1.isIPv6 ? 1 : 0) }
      .filter { seen.insert("\($0.port)/\($0.pid)").inserted }
  }
}

/// The Ports tab's grouping: by worktree (or none), then by process. Ports in the dynamic range
/// are counted, not listed: a BEAM node or a test run can hold hundreds.
public struct PortGroup: Equatable, Sendable, Identifiable {
  public struct ProcessPorts: Equatable, Sendable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let kind: ProcessKind
    public let fixed: [Listener]
    public let dynamicCount: Int
  }

  public var id: String { worktree ?? "" }
  /// nil: processes outside every watched worktree.
  public let worktree: String?
  public let processes: [ProcessPorts]

  /// macOS's ephemeral range (IANA dynamic ports).
  public static let dynamicPorts = 49152...65535

  public static func build(_ work: WorkProcesses) -> [PortGroup] {
    let byPid = Dictionary(grouping: work.ports, by: \.pid)
    var groups: [String?: [ProcessPorts]] = [:]
    for (pid, listeners) in byPid {
      let entry = work.entry(pid)
      let fixed = listeners.filter { !dynamicPorts.contains($0.port) }
      let row = ProcessPorts(
        pid: pid, name: entry?.name ?? "?", kind: entry?.kind ?? .other, fixed: fixed,
        dynamicCount: listeners.count - fixed.count)
      groups[entry?.worktree, default: []].append(row)
    }
    return groups.map { worktree, rows in
      PortGroup(
        worktree: worktree,
        processes: rows.sorted {
          ($0.fixed.first?.port ?? Int.max, $0.pid) < ($1.fixed.first?.port ?? Int.max, $1.pid)
        })
    }
    // Worktrees with fixed ports first, then those with only dynamic ones; processes outside
    // every worktree last.
    .sorted { a, b in
      let ka = (a.worktree == nil ? 1 : 0, a.processes.allSatisfy(\.fixed.isEmpty) ? 1 : 0, a.worktree ?? "")
      let kb = (b.worktree == nil ? 1 : 0, b.processes.allSatisfy(\.fixed.isEmpty) ? 1 : 0, b.worktree ?? "")
      return ka < kb
    }
  }
}
