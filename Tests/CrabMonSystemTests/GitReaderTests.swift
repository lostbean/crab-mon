import CrabMonCore
import Foundation
import Testing

@testable import CrabMonSystem

/// Fixture repos built with the installed git in a temporary home, so the user's config,
/// hooks and signing never apply (brief §5, Exams: git readers against generated repos).
final class GitFixtures: @unchecked Sendable {
  let root: String
  let home: String
  let reader: GitReader

  init() throws {
    root = NSTemporaryDirectory() + "crab-mon-git-" + UUID().uuidString
    home = root + "/home"
    try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    try
      "[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[init]\n\tdefaultBranch = main\n[protocol \"file\"]\n\tallow = always\n"
      .write(toFile: home + "/.gitconfig", atomically: true, encoding: .utf8)
    guard let located = GitReader.locate(configured: nil, home: home) else { throw FixtureError.noGit }
    reader = located.with(home: home, extraEnvironment: [:])
  }

  enum FixtureError: Error {
    case noGit
    case failed(String)
  }

  @discardableResult
  func git(_ dir: String, _ args: String...) throws -> String {
    let result = ProcessRunner.run(
      reader.git, ["-C", dir] + args, timeout: 20, environment: Git.environment(home: home))
    guard result.outcome == .exited(0) else {
      throw FixtureError.failed(
        args.joined(separator: " ") + ": " + String(decoding: result.stderr, as: UTF8.self))
    }
    return String(decoding: result.stdout, as: UTF8.self)
  }

  func write(_ path: String, _ text: String) throws {
    try FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try text.write(toFile: path, atomically: false, encoding: .utf8)
  }

  func repo(_ name: String, refFormat: String? = nil) throws -> String {
    let dir = root + "/" + name
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    if let refFormat {
      try git(dir, "init", "-q", "--ref-format=\(refFormat)")
    } else {
      try git(dir, "init", "-q")
    }
    try write(dir + "/a.txt", "a\n")
    try write(dir + "/b.txt", "b\n")
    try git(dir, "add", ".")
    try git(dir, "commit", "-q", "-m", "first")
    return dir
  }

  /// Staged, modified, both, renamed, deleted and untracked changes.
  func dirty(_ dir: String) throws {
    try write(dir + "/a.txt", "a2\n")
    try git(dir, "add", "a.txt")
    try write(dir + "/a.txt", "a3\n")
    try git(dir, "mv", "b.txt", "c.txt")
    try write(dir + "/new.txt", "n\n")
  }

  /// `git status --porcelain` (v1) counted the same way crab-mon counts.
  func reference(_ dir: String) throws -> (changed: Int, staged: Int, modified: Int, untracked: Int) {
    let lines = try git(dir, "status", "--porcelain").split(separator: "\n")
    var staged = 0
    var modified = 0
    var untracked = 0
    for line in lines {
      let x = line.first!
      let y = line.dropFirst().first!
      if x == "?" {
        untracked += 1
        continue
      }
      if x != " " { staged += 1 }
      if y != " " { modified += 1 }
    }
    return (lines.count, staged, modified, untracked)
  }

  deinit { try? FileManager.default.removeItem(atPath: root) }
}

@Suite(.serialized) struct GitReaderTests {
  func expectMatches(_ fixtures: GitFixtures, _ dir: String) throws {
    let expected = try fixtures.reference(dir)
    guard case .success(let status) = fixtures.reader.status(dir, cancel: nil) else {
      Issue.record("status failed in \(dir)")
      return
    }
    #expect(status.changedPaths == expected.changed)
    #expect(status.staged == expected.staged)
    #expect(status.modified == expected.modified)
    #expect(status.untracked == expected.untracked)
  }

  @Test func plainRepoMatchesGitStatusAndLeavesTheIndexAlone() throws {
    let f = try GitFixtures()
    let dir = try f.repo("plain")
    guard case .success(let clean) = f.reader.status(dir, cancel: nil) else {
      Issue.record("status failed")
      return
    }
    #expect(clean.isClean && clean.branch == "main")
    try f.dirty(dir)
    // Make the index stale (same content, new mtime): a locking status would rewrite it.
    try "a3\n".write(toFile: dir + "/a.txt", atomically: false, encoding: .utf8)
    let before =
      try FileManager.default.attributesOfItem(atPath: dir + "/.git/index")[.modificationDate] as? Date
    Thread.sleep(forTimeInterval: 1.1)
    try expectMatches(f, dir)
    let after =
      try FileManager.default.attributesOfItem(atPath: dir + "/.git/index")[.modificationDate] as? Date
    #expect(before == after, "crab-mon's status rewrote the index")
  }

  @Test func reftableRepo() throws {
    let f = try GitFixtures()
    let dir = try f.repo("reftable", refFormat: "reftable")
    try f.git(dir, "branch", "feature")
    try f.dirty(dir)
    try expectMatches(f, dir)
    guard case .success(let branches) = f.reader.branches(dir) else {
      Issue.record("for-each-ref failed")
      return
    }
    #expect(Set(branches.map(\.name)) == ["main", "feature"])
  }

  @Test func linkedWorktreeIsOneCheckout() throws {
    let f = try GitFixtures()
    let dir = try f.repo("main")
    try f.git(dir, "worktree", "add", "-q", "-b", "agent-1", f.root + "/main-agent-1")
    try f.git(dir, "worktree", "add", "-q", "-b", "gone", f.root + "/main-gone")
    try FileManager.default.removeItem(atPath: f.root + "/main-gone")
    try f.write(f.root + "/main-agent-1/x.txt", "x\n")
    try expectMatches(f, f.root + "/main-agent-1")

    let found = CheckoutFinder.find([WatchedFolder(path: f.root, depth: 1)], reader: f.reader)
    #expect(found.checkouts.count == 1)
    #expect(found.checkouts.first?.path == dir)
    guard case .success(let worktrees) = f.reader.worktrees(dir) else {
      Issue.record("worktree list failed")
      return
    }
    #expect(worktrees.count == 3)
    #expect(worktrees.first { $0.branch == "gone" }?.prunable == true)
    #expect(worktrees.first { $0.branch == "agent-1" }?.prunable == false)
  }

  @Test func submoduleRepo() throws {
    let f = try GitFixtures()
    let sub = try f.repo("sub")
    let dir = try f.repo("super")
    try f.git(dir, "submodule", "add", "-q", sub, "sub")
    try f.git(dir, "commit", "-q", "-m", "add sub")
    try f.write(dir + "/sub/a.txt", "changed in sub\n")
    try expectMatches(f, dir)
    // The submodule is inside the checkout, so scanning stops at the superproject.
    let found = CheckoutFinder.find([WatchedFolder(path: f.root, depth: 2)], reader: f.reader)
    #expect(Set(found.checkouts.map(\.path)) == [sub, dir])
  }

  @Test func sparseCheckout() throws {
    let f = try GitFixtures()
    let dir = try f.repo("sparse")
    try f.write(dir + "/docs/x.md", "x\n")
    try f.write(dir + "/src/y.swift", "y\n")
    try f.git(dir, "add", ".")
    try f.git(dir, "commit", "-q", "-m", "tree")
    try f.git(dir, "sparse-checkout", "set", "src")
    try f.write(dir + "/src/y.swift", "y2\n")
    try expectMatches(f, dir)
  }

  @Test func bareRepoIsFoundAndHasNoStatus() throws {
    let f = try GitFixtures()
    let src = try f.repo("src")
    try f.git(f.root, "clone", "-q", "--bare", src, f.root + "/bare.git")
    let found = CheckoutFinder.find([WatchedFolder(path: f.root, depth: 1)], reader: f.reader)
    #expect(found.checkouts.first { $0.path.hasSuffix("bare.git") }?.bare == true)
    guard case .failure(let problem) = f.reader.status(f.root + "/bare.git", cancel: nil) else {
      Issue.record("status in a bare repo must fail")
      return
    }
    #expect(problem == .bare)
  }

  @Test func dubiousOwnershipIsNamedNeverClean() throws {
    let f = try GitFixtures()
    let dir = try f.repo("dubious")
    let suspicious = f.reader.with(home: f.home, extraEnvironment: ["GIT_TEST_ASSUME_DIFFERENT_OWNER": "1"])
    guard case .failure(let problem) = suspicious.status(dir, cancel: nil) else {
      Issue.record("a repo owned by someone else must not report a status")
      return
    }
    #expect(problem == .dubiousOwnership)
  }

  @Test func cancelKillsAWaitingRun() {
    let token = ProcessRunner.CancelToken()
    token.cancel()
    let result = ProcessRunner.run("/bin/sleep", ["5"], timeout: 10, cancel: token)
    #expect(result.outcome == .cancelled)
  }
}
