import Foundation
import Testing

@testable import CrabMonCore

@Suite struct PortsTests {
  @Test func classifiesClaudeNodeAndBeam() {
    #expect(ProcessKind.classify(executable: "/Users/u/.local/bin/claude", argv: ["claude"]) == .claude)
    #expect(
      ProcessKind.classify(
        executable: "/opt/homebrew/bin/node",
        argv: ["node", "--no-warnings", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"])
        == .claude)
    #expect(ProcessKind.classify(executable: "/opt/homebrew/bin/node", argv: ["node", "server.js"]) == .node)
    #expect(ProcessKind.classify(executable: "/x/erts-15/bin/beam.smp", argv: ["beam.smp"]) == .beam)
    #expect(ProcessKind.classify(executable: "/usr/bin/python3", argv: ["python3"]) == .other)
    // The native install names its binary after the version; argv[0] still says claude.
    #expect(
      ProcessKind.classify(
        executable: "/Users/u/.local/share/claude/versions/2.1.346", argv: ["claude", "mcp"])
        == .claude)
  }

  @Test func countsByWorktree() {
    let work = WorkProcesses(processes: [
      .init(pid: 1, name: "node", kind: .node, cwd: "/r/a", worktree: "/r"),
      .init(pid: 2, name: "beam.smp", kind: .beam, cwd: "/r", worktree: "/r"),
      .init(pid: 3, name: "node", kind: .node, cwd: "/s", worktree: "/s"),
      .init(pid: 4, name: "x", kind: .other, cwd: "/tmp", worktree: nil),
    ])
    #expect(work.counts(in: ["/r"]) == [.node: 1, .beam: 1])
    #expect(work.counts() == [.node: 2, .beam: 1])
    #expect(work.inWorktrees == 3)
  }

  @Test func groupsFoldDualStackAndCountDynamicPorts() {
    var listeners = [
      Listener(pid: 1, port: 3000, address: "127.0.0.1", isIPv6: false),
      Listener(pid: 1, port: 3000, address: "::1", isIPv6: true),
      Listener(pid: 2, port: 8080, address: "0.0.0.0", isIPv6: false),
    ]
    listeners += (0..<300).map { Listener(pid: 2, port: 49152 + $0, address: "127.0.0.1", isIPv6: false) }
    let work = WorkProcesses(
      processes: [
        .init(pid: 1, name: "node", kind: .node, cwd: "/r", worktree: "/r"),
        .init(pid: 2, name: "beam.smp", kind: .beam, cwd: "/tmp", worktree: nil),
      ], listeners: listeners)
    let groups = PortGroup.build(work)
    #expect(groups.map(\.worktree) == ["/r", nil])
    #expect(groups[0].processes[0].fixed.map(\.port) == [3000])
    #expect(groups[1].processes[0].fixed.map(\.port) == [8080])
    #expect(groups[1].processes[0].dynamicCount == 300)
    #expect(!groups[1].processes[0].fixed[0].isLoopback)
  }

  @Test func worktreesWithOnlyDynamicPortsComeAfterThoseWithFixedOnes() {
    let work = WorkProcesses(
      processes: [
        .init(pid: 1, name: "claude", kind: .claude, cwd: "/a", worktree: "/a"),
        .init(pid: 2, name: "node", kind: .node, cwd: "/b", worktree: "/b"),
      ],
      listeners: [
        Listener(pid: 1, port: 50000, address: "127.0.0.1", isIPv6: false),
        Listener(pid: 2, port: 3000, address: "127.0.0.1", isIPv6: false),
      ])
    #expect(PortGroup.build(work).map(\.worktree) == ["/b", "/a"])
  }
}
