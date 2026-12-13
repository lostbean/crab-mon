import Foundation
import Testing

@testable import CrabMonSystem

@Suite struct ProcessRunnerTests {
  @Test func capturesStdoutAndExitCode() {
    let result = ProcessRunner.run("/bin/echo", ["hello"], timeout: 5)
    #expect(result.outcome == .exited(0))
    #expect(String(decoding: result.stdout, as: UTF8.self) == "hello\n")
  }

  @Test func reportsNonZeroExit() {
    let result = ProcessRunner.run("/bin/sh", ["-c", "exit 3"], timeout: 5)
    #expect(result.outcome == .exited(3))
  }

  @Test func killsTheWholeProcessGroupOnTimeout() throws {
    let marker = FileManager.default.temporaryDirectory
      .appendingPathComponent("crab-runner-\(UUID().uuidString)").path
    let start = Date()
    // The child spawns a grandchild that would touch the marker after 3 s if it survived.
    let result = ProcessRunner.run("/bin/sh", ["-c", "(sleep 3; touch \(marker)) & sleep 30"], timeout: 0.5)
    #expect(result.outcome == .timedOut)
    #expect(Date().timeIntervalSince(start) < 5)
    Thread.sleep(forTimeInterval: 3.5)
    #expect(!FileManager.default.fileExists(atPath: marker))
  }

  @Test func missingExecutableIsAnError() {
    let result = ProcessRunner.run("/nonexistent/bin", [], timeout: 1)
    if case .spawnFailed = result.outcome {
    } else {
      Issue.record("expected spawnFailed, got \(result.outcome)")
    }
  }
}

@Suite struct NoLeakedChildrenTests {
  /// Other suites run processes in parallel, so this checks its own pids, not the shared count.
  @Test func aTimedOutRunLeavesNoChildOrGrandchild() throws {
    let file = NSTemporaryDirectory() + "crab-mon-grandchild-" + UUID().uuidString
    _ = ProcessRunner.run(
      "/bin/sh", ["-c", "sleep 30 & echo $! > \(file); echo $$ >> \(file); sleep 30"], timeout: 0.5)
    let pids = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").compactMap {
      Int32($0)
    }
    #expect(pids.count == 2)
    for pid in pids {
      #expect(kill(pid, 0) != 0, "pid \(pid) still alive")
      #expect(!ProcessRunner.liveChildren.contains(pid))
    }
  }
}

@Suite struct BusyPoolTests {
  /// On CI the shared dispatch pool was busy with git runs and output came back empty.
  @Test func outputIsCompleteWhileTheDispatchPoolIsSaturated() {
    let release = DispatchSemaphore(value: 0)
    let blockers = 128
    for _ in 0..<blockers { DispatchQueue.global(qos: .utility).async { release.wait() } }
    defer { for _ in 0..<blockers { release.signal() } }
    let result = ProcessRunner.run("/bin/echo", ["hello"], timeout: 10)
    #expect(result.outcome == .exited(0))
    #expect(String(decoding: result.stdout, as: UTF8.self) == "hello\n")
  }
}
