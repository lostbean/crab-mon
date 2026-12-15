import Foundation
import Testing

@testable import CrabMonCore

@Suite struct GitTests {
  @Test func statusParsesBranchCountsAndRenames() {
    let fields = [
      "# branch.oid abc", "# branch.head main", "# branch.upstream origin/main", "# branch.ab +2 -1",
      "1 M. N... 100644 100644 100644 a b a.txt", "1 .M N... 100644 100644 100644 a b b.txt",
      "2 R. N... 100644 100644 100644 a b R100 new.txt", "old.txt", "u UU N... 1 2 3 4 a b c d x.txt",
      "? untracked.txt", "! ignored.o",
    ]
    let status = GitStatus.parse(Data((fields.joined(separator: "\0") + "\0").utf8))
    #expect(status.branch == "main" && status.upstream == "origin/main")
    #expect(status.ahead == 2 && status.behind == 1)
    #expect(status.staged == 2 && status.modified == 1 && status.conflicted == 1 && status.untracked == 1)
    #expect(status.changedPaths == 5)
  }

  @Test func detachedHeadHasNoBranch() {
    let status = GitStatus.parse(Data("# branch.oid abc\0# branch.head (detached)\0".utf8))
    #expect(status.detached && status.branch == nil && status.isClean)
  }

  @Test func worktreeListParsesRecords() {
    let text =
      "worktree /r\0HEAD 1\0branch refs/heads/main\0\0worktree /r-x\0HEAD 2\0detached\0locked\0\0"
      + "worktree /r-gone\0HEAD 3\0branch refs/heads/gone\0prunable gitdir file points to non-existent location\0\0"
    let list = GitWorktree.parseList(Data(text.utf8))
    #expect(list.map(\.path) == ["/r", "/r-x", "/r-gone"])
    #expect(list[0].branch == "main" && list[1].detached && list[1].locked && list[2].prunable)
  }

  @Test func refsParse() {
    let line =
      "refs/heads/feat/x\0abc\01700000000\0origin/feat/x\0ahead 1\nrefs/heads/main\0def\01700000001\0\0\n"
    let branches = GitBranch.parseRefs(Data(line.utf8))
    #expect(branches.map(\.name) == ["feat/x", "main"])
    #expect(branches[0].track == "ahead 1" && branches[1].upstream == nil)
  }

  @Test func scanStopsAtTheFirstCheckoutAndSkipsBuildFolders() {
    let tree: [String: [String]] = [
      "/w": ["a", "b", ".hidden", "node_modules"], "/w/a": ["inner"], "/w/b": ["c"], "/w/b/c": [],
      "/w/node_modules": ["pkg"],
    ]
    let checkouts: Set<String> = ["/w/a", "/w/a/inner", "/w/b/c", "/w/node_modules/pkg", "/w/.hidden"]
    let kind: (String) -> WatchedFolder.Entry = { checkouts.contains($0) ? .checkout : .folder }
    let children: (String) -> [String] = { tree[$0] ?? [] }
    #expect(WatchedFolder(path: "/w", depth: 0).scan(kind: kind, children: children).isEmpty)
    #expect(WatchedFolder(path: "/w", depth: 1).scan(kind: kind, children: children).map(\.path) == ["/w/a"])
    #expect(
      WatchedFolder(path: "/w", depth: 2).scan(kind: kind, children: children).map(\.path) == [
        "/w/a", "/w/b/c",
      ])
    #expect(WatchedFolder(path: "/w/a").scan(kind: kind, children: children).map(\.path) == ["/w/a"])
  }

  @Test func refPathsOnly() {
    let checkout = Checkout(commonDir: "/r/.git", path: "/r", bare: false)
    for path in [
      "/r/.git/HEAD", "/r/.git/packed-refs", "/r/.git/refs/heads/x", "/r/.git/reftable/tables.list",
      "/r/.git/worktrees/a/HEAD",
    ] {
      #expect(checkout.isRefPath(path), "\(path)")
    }
    for path in [
      "/r/.git/objects/ab/cd", "/r/.git/index", "/r/.git/refs/heads/x.lock", "/r/.git/worktrees/a/index",
      "/r/src/x", "/r/.gitx/HEAD",
    ] {
      #expect(!checkout.isRefPath(path), "\(path)")
    }
  }

  @Test func throttleAllowsOneRefreshPer30s() {
    var throttle = RefreshThrottle()
    let t = Date(timeIntervalSince1970: 1000)
    #expect(throttle.due("r", now: t) == t)
    throttle.ran("r", at: t)
    #expect(throttle.due("r", now: t.addingTimeInterval(5)) == t.addingTimeInterval(30))
    #expect(throttle.due("r", now: t.addingTimeInterval(40)) == t.addingTimeInterval(40))
  }

  @Test func locatorNeverPicksTheShimWithoutDeveloperTools() {
    let executable: Set<String> = ["/usr/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git"]
    let isExec: (String) -> Bool = { executable.contains($0) }
    #expect(
      GitLocator.choose(
        configured: nil, candidates: ["/opt/homebrew/bin/git"], developerDir: nil, isExecutable: isExec)
        == nil)
    #expect(
      GitLocator.choose(
        configured: nil, candidates: [], developerDir: "/Library/Developer/CommandLineTools",
        isExecutable: isExec)
        == "/usr/bin/git")
    #expect(
      GitLocator.choose(
        configured: "/nope/git", candidates: ["/usr/bin/git"], developerDir: nil, isExecutable: isExec) == nil
    )
  }

  @Test func theMenuListsEveryInstalledGitInSearchOrder() {
    let executable: Set<String> = ["/usr/local/bin/git", "/opt/homebrew/bin/git", "/usr/bin/git"]
    let isExec: (String) -> Bool = { executable.contains($0) }
    let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/run/current-system/sw/bin/git"]
    #expect(
      GitLocator.available(candidates: candidates, developerDir: nil, isExecutable: isExec)
        == ["/opt/homebrew/bin/git", "/usr/local/bin/git"])
    // The shim is listed only when the developer tools behind it hold a git.
    #expect(
      GitLocator.available(
        candidates: candidates, developerDir: "/Library/Developer/CommandLineTools",
        isExecutable: { isExec($0) || $0 == "/Library/Developer/CommandLineTools/usr/bin/git" })
        == ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"])
  }

  @Test func theMenuNamesEachGitBySource() {
    #expect(GitLocator.source(of: "/opt/homebrew/bin/git", home: "/Users/u") == "Homebrew")
    #expect(GitLocator.source(of: "/etc/profiles/per-user/u/bin/git", home: "/Users/u") == "Nix user profile")
    #expect(GitLocator.source(of: "/usr/bin/git", home: "/Users/u") == "Xcode command line tools")
    #expect(GitLocator.source(of: "/Users/u/bin/git", home: "/Users/u") == "~/bin/git")
    #expect(GitLocator.source(of: "/opt/git/bin/git", home: "/Users/u") == "/opt/git/bin/git")
  }

  @Test func sessionsAttachToTheDeepestWorktree() {
    let worktrees = ["/r", "/r/.claude/worktrees/a", "/r2"]
    #expect(
      WorktreeSessions.owner(of: "/r/.claude/worktrees/a/src", among: worktrees) == "/r/.claude/worktrees/a")
    #expect(WorktreeSessions.owner(of: "/r/src", among: worktrees) == "/r")
    #expect(WorktreeSessions.owner(of: "/r2x", among: worktrees) == nil)
  }

  @Test func problemsAreClassified() {
    #expect(
      GitProblem.classify(stderr: "fatal: detected dubious ownership in repository at '/x'")
        == .dubiousOwnership)
    #expect(GitProblem.classify(stderr: "fatal: this operation must be run in a work tree") == .bare)
    #expect(
      GitProblem.classify(stderr: "fatal: not a git repository (or any of the parent directories): .git")
        == .notARepository)
  }
}
