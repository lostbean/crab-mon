import CrabMonCore
import Darwin
import Foundation

/// Runs git for watched checkouts (brief §5, Watched checkouts and Isolation): at most 4 git
/// processes at once across crab-mon, status with a 10 s deadline and lists with 5 s, each in
/// its own process group, never taking optional locks.
public final class GitReader: Sendable {
  public static let statusDeadline: TimeInterval = 10
  public static let listDeadline: TimeInterval = 5
  public static let maxConcurrent = 4

  public let git: String
  public let version: String
  private let home: String
  /// Added to git's environment; tests use it for git's own test switches.
  private let extraEnvironment: [String: String]
  private let slots = DispatchSemaphore(value: GitReader.maxConcurrent)

  /// Finds a real git and records its version; nil when none is installed.
  public static func locate(configured: String?, home: String = NSHomeDirectory()) -> GitReader? {
    guard
      let path = GitLocator.choose(
        configured: configured, candidates: GitLocator.candidates(home: home, user: user),
        developerDir: developerDir(), isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
    else { return nil }
    let result = ProcessRunner.run(path, ["--version"], timeout: 5, environment: Git.environment(home: home))
    guard result.outcome == .exited(0) else { return nil }
    let version = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(
      in: .whitespacesAndNewlines)
    return GitReader(git: path, version: version, home: home)
  }

  /// Every installed git crab-mon could use, in the order it looks for one: the choices Settings
  /// offers. Runs `xcode-select`, so call it off the main thread.
  public static func installed(home: String = NSHomeDirectory()) -> [String] {
    GitLocator.available(
      candidates: GitLocator.candidates(home: home, user: user), developerDir: developerDir(),
      isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
  }

  private static var user: String { String(cString: getpwuid(getuid()).pointee.pw_name) }

  private static func developerDir() -> String? {
    let result = ProcessRunner.run("/usr/bin/xcode-select", ["-p"], timeout: 5)
    guard result.outcome == .exited(0) else { return nil }
    return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  init(git: String, version: String, home: String, extraEnvironment: [String: String] = [:]) {
    self.git = git
    self.version = version
    self.home = home
    self.extraEnvironment = extraEnvironment
  }

  /// A reader for tests: same git, other home and environment.
  func with(home: String, extraEnvironment: [String: String]) -> GitReader {
    GitReader(git: git, version: version, home: home, extraEnvironment: extraEnvironment)
  }

  /// Runs `git -C dir <arguments>` once a slot is free. A cancelled token gives up waiting too.
  public func run(
    in dir: String, _ arguments: [String], deadline: TimeInterval, cancel: ProcessRunner.CancelToken? = nil
  ) -> Result<Data, GitProblem> {
    while slots.wait(timeout: .now() + 0.2) == .timedOut {
      if cancel?.isCancelled == true { return .failure(.cancelled) }
    }
    defer { slots.signal() }
    let result = ProcessRunner.run(
      git, Git.baseArguments + ["-C", dir] + arguments, timeout: deadline,
      environment: Git.environment(home: home).merging(extraEnvironment) { _, new in new }, cancel: cancel)
    switch result.outcome {
    case .exited(0): return .success(result.stdout)
    case .timedOut: return .failure(.timedOut)
    case .cancelled: return .failure(.cancelled)
    case .spawnFailed: return .failure(.notInstalled)
    case .exited, .signaled:
      return .failure(GitProblem.classify(stderr: String(decoding: result.stderr, as: UTF8.self)))
    }
  }

  /// The absolute common dir and whether it is bare.
  public func identify(_ dir: String) -> Result<(commonDir: String, bare: Bool), GitProblem> {
    run(
      in: dir, ["rev-parse", "--path-format=absolute", "--git-common-dir", "--is-bare-repository"],
      deadline: Self.listDeadline
    ).flatMap { data in
      let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
      guard lines.count == 2 else { return .failure(.failed("unexpected rev-parse output")) }
      let common = URL(fileURLWithPath: lines[0]).standardizedFileURL.resolvingSymlinksInPath().path
      return .success((common, lines[1] == "true"))
    }
  }

  public func status(_ worktree: String, cancel: ProcessRunner.CancelToken?) -> Result<GitStatus, GitProblem>
  {
    run(
      in: worktree, ["status", "--porcelain=v2", "--branch", "-z"], deadline: Self.statusDeadline,
      cancel: cancel
    )
    .map(GitStatus.parse)
  }

  public func worktrees(_ dir: String) -> Result<[GitWorktree], GitProblem> {
    run(in: dir, ["worktree", "list", "--porcelain", "-z"], deadline: Self.listDeadline).map(
      GitWorktree.parseList)
  }

  public func branches(_ dir: String) -> Result<[GitBranch], GitProblem> {
    run(in: dir, ["for-each-ref", "--format=" + Git.refFormat, "refs/heads"], deadline: Self.listDeadline)
      .map(GitBranch.parseRefs)
  }

  /// Commit times for detached heads, in one call.
  public func commitTimes(_ dir: String, _ commits: [String]) -> [String: Date] {
    guard !commits.isEmpty,
      case .success(let data) = run(
        in: dir, ["show", "-s", "--format=%H %ct"] + commits, deadline: Self.listDeadline)
    else { return [:] }
    var times: [String: Date] = [:]
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
      let parts = line.split(separator: " ")
      if parts.count == 2, let seconds = TimeInterval(parts[1]) {
        times[String(parts[0])] = Date(timeIntervalSince1970: seconds)
      }
    }
    return times
  }
}

/// Finds checkouts under the watched folders and deduplicates them by common dir.
public enum CheckoutFinder {
  public static func kind(_ path: String) -> WatchedFolder.Entry {
    let fm = FileManager.default
    if fm.fileExists(atPath: path + "/.git") { return .checkout }
    var isDir: ObjCBool = false
    if fm.fileExists(atPath: path + "/HEAD"), fm.fileExists(atPath: path + "/objects", isDirectory: &isDir),
      isDir.boolValue, fm.fileExists(atPath: path + "/refs")
    {
      return .bare
    }
    return .folder
  }

  public static func children(_ path: String) -> [String] {
    let url = URL(fileURLWithPath: path)
    let entries =
      (try? FileManager.default.contentsOfDirectory(
        at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])) ?? []
    return entries.compactMap { entry in
      let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      return values?.isDirectory == true && values?.isSymbolicLink != true ? entry.lastPathComponent : nil
    }
  }

  public struct Found: Sendable {
    public let checkouts: [Checkout]
    /// Folders found but refused by git, with why.
    public let problems: [String: GitProblem]
  }

  public static func find(_ folders: [WatchedFolder], reader: GitReader) -> Found {
    var byCommon: [String: Checkout] = [:]
    var problems: [String: GitProblem] = [:]
    let paths = folders.flatMap { $0.scan(kind: kind, children: children) }
    // Identified in parallel; the reader still runs at most 4 git processes at once.
    let ids = UnsafeMutableBufferPointer<Result<(commonDir: String, bare: Bool), GitProblem>?>.allocate(
      capacity: paths.count)
    ids.initialize(repeating: nil)
    defer { ids.deallocate() }
    DispatchQueue.concurrentPerform(iterations: paths.count) { ids[$0] = reader.identify(paths[$0].path) }
    for (index, (path, bare)) in paths.enumerated() {
      switch ids[index] {
      case nil: continue
      case .failure(let problem): problems[path] = problem
      case .success(let id):
        let candidate = Checkout(commonDir: id.commonDir, path: path, bare: bare || id.bare)
        // Prefer the main worktree's folder: the one whose .git is the common dir itself.
        if let existing = byCommon[id.commonDir] {
          let isMain = id.commonDir == path + "/.git" || id.commonDir == path
          if isMain && existing.path != path { byCommon[id.commonDir] = candidate }
        } else {
          byCommon[id.commonDir] = candidate
        }
      }
    }
    return Found(checkouts: byCommon.values.sorted { $0.path < $1.path }, problems: problems)
  }
}
