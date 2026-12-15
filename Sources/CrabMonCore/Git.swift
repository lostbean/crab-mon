import Foundation

/// Pure git rules for watched checkouts (brief §5, Watched checkouts). Everything here parses
/// output of `git` run by CrabMonSystem; nothing reads `.git` by hand (rejected alternative).
public enum Git {
  /// The flags every crab-mon git call carries: no optional locks, so `status` never rewrites
  /// the index (crab-mon writes nothing outside its own folder), no fsmonitor hook, no pager.
  public static let baseArguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "--no-pager"]

  public static func environment(home: String) -> [String: String] {
    [
      "HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0",
      "GIT_OPTIONAL_LOCKS": "0",
    ]
  }

  /// The ref formats for-each-ref is asked for, NUL-separated per field.
  public static let refFormat =
    "%(refname)%00%(objectname)%00%(committerdate:unix)%00%(upstream:short)%00%(upstream:track,nobracket)"
}

// MARK: Errors

public enum GitProblem: Error, Equatable, Hashable, Sendable {
  case notInstalled
  case dubiousOwnership
  case notARepository
  case bare
  case timedOut
  case cancelled
  case accessDenied
  case failed(String)

  /// Classifies a failed git run from its stderr (LC_ALL=C, so the text is stable).
  public static func classify(stderr: String) -> GitProblem {
    let text = stderr.lowercased()
    if text.contains("dubious ownership") { return .dubiousOwnership }
    if text.contains("must be run in a work tree") { return .bare }
    if text.contains("not a git repository") { return .notARepository }
    if text.contains("operation not permitted") || text.contains("permission denied") { return .accessDenied }
    let line = stderr.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    return .failed(String((line ?? "git failed").prefix(120)))
  }

  public var label: String {
    switch self {
    case .notInstalled: "git not installed"
    case .dubiousOwnership: "owned by another user"
    case .notARepository: "not a git repository"
    case .bare: "bare repository"
    case .timedOut: "timed out"
    case .cancelled: "cancelled"
    case .accessDenied: "access denied"
    case .failed: "git error"
    }
  }

  public var nextStep: String {
    switch self {
    case .notInstalled: "Install git, or set its path in Settings."
    case .dubiousOwnership:
      "git refuses repositories owned by another user; add it to safe.directory to include it."
    case .notARepository: "The folder is no longer a checkout; remove it or find checkouts again."
    case .bare: "Bare repositories have no working tree to check."
    case .timedOut: "git took longer than its limit; it will be tried on the next open."
    case .cancelled: "Checked again on the next open."
    case .accessDenied: "Allow crab-mon in System Settings › Privacy & Security › Files and Folders."
    case .failed(let line): line
    }
  }
}

// MARK: Status

/// `git status --porcelain=v2 --branch -z`, reduced to counts. A failed run is `unknown`, never
/// clean (brief §5, Exams).
public struct GitStatus: Equatable, Sendable {
  public var branch: String?
  public var detached = false
  public var upstream: String?
  public var ahead = 0
  public var behind = 0
  public var staged = 0
  public var modified = 0
  public var untracked = 0
  public var conflicted = 0

  public init() {}

  public var isClean: Bool { staged == 0 && modified == 0 && untracked == 0 && conflicted == 0 }
  /// Paths with any change; a path both staged and modified counts once.
  public var changedPaths = 0

  public static func parse(_ data: Data) -> GitStatus {
    var status = GitStatus()
    let fields = data.split(separator: 0, omittingEmptySubsequences: false).map {
      String(decoding: $0, as: UTF8.self)
    }
    var index = 0
    while index < fields.count {
      let field = fields[index]
      index += 1
      guard let kind = field.first else { continue }
      switch kind {
      case "#":
        let parts = field.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { continue }
        switch parts[1] {
        case "branch.head":
          if parts[2] == "(detached)" { status.detached = true } else { status.branch = parts[2] }
        case "branch.upstream": status.upstream = parts[2]
        case "branch.ab":
          let ab = parts[2].split(separator: " ")
          if ab.count == 2 {
            status.ahead = Int(ab[0].dropFirst()) ?? 0
            status.behind = Int(ab[1].dropFirst()) ?? 0
          }
        default: break
        }
      case "1", "2":
        let xy = field.split(separator: " ", maxSplits: 2)
        guard xy.count > 1, xy[1].count == 2 else { continue }
        let x = xy[1].first!
        let y = xy[1].last!
        if x != "." { status.staged += 1 }
        if y != "." { status.modified += 1 }
        status.changedPaths += 1
        // A rename or copy carries its original path as the next NUL-separated field.
        if kind == "2" { index += 1 }
      case "u":
        status.conflicted += 1
        status.changedPaths += 1
      case "?":
        status.untracked += 1
        status.changedPaths += 1
      default: break
      }
    }
    return status
  }
}

// MARK: Worktrees and refs

public struct GitWorktree: Equatable, Sendable {
  public var path: String
  public var head: String?
  /// Short branch name, nil when detached.
  public var branch: String?
  public var bare = false
  public var detached = false
  public var locked = false
  /// Its folder is gone; git lists it until `git worktree prune`. Shown as "missing".
  public var prunable = false

  public init(path: String) { self.path = path }

  /// `git worktree list --porcelain -z`: attribute fields end with NUL, records with an extra NUL.
  public static func parseList(_ data: Data) -> [GitWorktree] {
    var result: [GitWorktree] = []
    var current: GitWorktree?
    for raw in data.split(separator: 0, omittingEmptySubsequences: false) {
      let field = String(decoding: raw, as: UTF8.self)
      if field.isEmpty {
        if let done = current { result.append(done) }
        current = nil
        continue
      }
      let parts = field.split(separator: " ", maxSplits: 1).map(String.init)
      let value = parts.count > 1 ? parts[1] : ""
      switch parts[0] {
      case "worktree":
        if let done = current { result.append(done) }
        current = GitWorktree(path: value)
      case "HEAD": current?.head = value
      case "branch": current?.branch = value.hasPrefix("refs/heads/") ? String(value.dropFirst(11)) : value
      case "bare": current?.bare = true
      case "detached": current?.detached = true
      case "locked": current?.locked = true
      case "prunable": current?.prunable = true
      default: break
      }
    }
    if let done = current { result.append(done) }
    return result
  }
}

public struct GitBranch: Equatable, Sendable {
  public let name: String
  public let commit: String
  public let committed: Date
  public let upstream: String?
  /// "ahead 2, behind 1", "gone", or nil when even with its upstream.
  public let track: String?

  public init(name: String, commit: String, committed: Date, upstream: String?, track: String?) {
    self.name = name
    self.commit = commit
    self.committed = committed
    self.upstream = upstream
    self.track = track
  }

  /// `git for-each-ref --format=<Git.refFormat> refs/heads`, one line per branch.
  public static func parseRefs(_ data: Data) -> [GitBranch] {
    String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
      let parts = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
      guard parts.count == 5, parts[0].hasPrefix("refs/heads/"), let seconds = TimeInterval(parts[2]) else {
        return nil
      }
      return GitBranch(
        name: String(parts[0].dropFirst(11)), commit: parts[1],
        committed: Date(timeIntervalSince1970: seconds),
        upstream: parts[3].isEmpty ? nil : parts[3], track: parts[4].isEmpty ? nil : parts[4])
    }
  }
}

// MARK: Checkouts

/// One repository found in the watched folders, after deduplication by common dir.
public struct Checkout: Equatable, Sendable, Identifiable {
  public var id: String { commonDir }
  /// Absolute `--git-common-dir`; the key two paths into one repository share.
  public let commonDir: String
  /// The folder found while scanning (the main worktree, or the bare repository).
  public let path: String
  public let bare: Bool

  public init(commonDir: String, path: String, bare: Bool) {
    self.commonDir = commonDir
    self.path = path
    self.bare = bare
  }

  public var name: String { URL(fileURLWithPath: path).lastPathComponent }

  /// Paths whose change means the worktree or branch lists changed: refs, packed refs, reftable,
  /// HEAD, and the linked worktrees' admin folders. Objects, index and logs are ignored.
  public func isRefPath(_ changed: String) -> Bool {
    guard changed.hasPrefix(commonDir + "/") else { return false }
    let rest = changed.dropFirst(commonDir.count + 1)
    if rest.hasSuffix(".lock") { return false }
    return rest == "HEAD" || rest == "packed-refs" || rest.hasPrefix("refs/") || rest == "refs"
      || rest.hasPrefix("reftable")
      || (rest.hasPrefix("worktrees/") && !rest.contains("/index") && !rest.contains("/logs/"))
      || rest == "worktrees"
  }
}

/// A watched folder (brief §5, Watched checkouts): scanned to `depth` levels, stopping at the
/// first checkout on each branch of the tree.
public struct WatchedFolder: Codable, Equatable, Hashable, Sendable {
  public var path: String
  public var depth: Int

  public init(path: String, depth: Int = 0) {
    self.path = path
    self.depth = depth
  }

  public static let maxDepth = 4

  /// Folders never descended into: build output and dependency caches hold vendored `.git`
  /// directories that are not the user's projects.
  public static let skipped: Set<String> = [
    "node_modules", "_build", "deps", ".venv", "venv", "dist-newstyle", "target", "build", "DerivedData",
    ".build", "Pods", "vendor",
  ]

  public enum Entry: Equatable, Sendable {
    /// Has a `.git` folder or file.
    case checkout
    /// Has HEAD, objects and refs at its top.
    case bare
    case folder
  }

  /// The checkouts under this folder. `kind` says what a path is; `children` lists a folder's
  /// subfolders by name. Hidden folders are skipped.
  public func scan(kind: (String) -> Entry, children: (String) -> [String]) -> [(path: String, bare: Bool)] {
    var found: [(String, Bool)] = []
    func visit(_ path: String, _ level: Int) {
      switch kind(path) {
      case .checkout: found.append((path, false))
      case .bare: found.append((path, true))
      case .folder:
        guard level < depth else { return }
        for name in children(path).sorted() where !name.hasPrefix(".") && !Self.skipped.contains(name) {
          visit(path + "/" + name, level + 1)
        }
      }
    }
    visit(path, 0)
    return found.map { (path: $0.0, bare: $0.1) }
  }
}

/// Which live session belongs to which worktree: the worktree whose path is the longest prefix
/// of the session's cwd.
public enum WorktreeSessions {
  public static func owner(of cwd: String, among worktrees: [String]) -> String? {
    worktrees.filter { cwd == $0 || cwd.hasPrefix($0 + "/") }.max { $0.count < $1.count }
  }
}

/// At most one list refresh per checkout per 30 s (brief §5, Watched checkouts).
public struct RefreshThrottle: Sendable {
  public static let interval: TimeInterval = 30
  private var last: [String: Date] = [:]

  public init() {}

  /// When the refresh for `key` may run: now, or the end of its 30 s window.
  public func due(_ key: String, now: Date) -> Date {
    guard let previous = last[key] else { return now }
    return max(now, previous.addingTimeInterval(Self.interval))
  }

  public mutating func ran(_ key: String, at: Date) { last[key] = at }
}

/// Picks a real git (brief §5, Watched checkouts): the configured path, then well-known install
/// locations, and `/usr/bin/git` only when the developer tools behind that shim are installed,
/// so crab-mon never triggers the "install command line tools" dialog.
public enum GitLocator {
  public static func candidates(home: String, user: String) -> [String] {
    [
      "/opt/homebrew/bin/git", "/usr/local/bin/git", "/etc/profiles/per-user/\(user)/bin/git",
      "/run/current-system/sw/bin/git", home + "/.nix-profile/bin/git",
    ]
  }

  public static func choose(
    configured: String?, candidates: [String], developerDir: String?, isExecutable: (String) -> Bool
  ) -> String? {
    if let configured, !configured.isEmpty { return isExecutable(configured) ? configured : nil }
    if let found = candidates.first(where: isExecutable) { return found }
    if let developerDir, isExecutable(developerDir + "/usr/bin/git") { return "/usr/bin/git" }
    return nil
  }

  /// A short name for where a git comes from, for the Settings menu; a path crab-mon doesn't know
  /// is shown with the home folder as `~`.
  public static func source(of path: String, home: String) -> String {
    switch path {
    case "/opt/homebrew/bin/git": return "Homebrew"
    case "/usr/local/bin/git": return "/usr/local"
    case "/run/current-system/sw/bin/git": return "Nix system profile"
    case home + "/.nix-profile/bin/git": return "Nix home profile"
    case "/usr/bin/git": return "Xcode command line tools"
    default:
      if path.hasPrefix("/etc/profiles/per-user/") { return "Nix user profile" }
      return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
  }

  /// Every git `choose` could pick without a configured path, in its order: the choices Settings
  /// offers.
  public static func available(candidates: [String], developerDir: String?, isExecutable: (String) -> Bool)
    -> [String]
  {
    var found = candidates.filter(isExecutable)
    if let developerDir, isExecutable(developerDir + "/usr/bin/git") { found.append("/usr/bin/git") }
    return found
  }
}

/// "Active" (brief §5, UI): changed within the last `days` days.
public enum Activity {
  public static let defaultDays = 7

  public static func isActive(_ date: Date?, now: Date, days: Int) -> Bool {
    guard let date else { return false }
    return now.timeIntervalSince(date) <= TimeInterval(days) * 86_400
  }
}
