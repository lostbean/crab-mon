import Foundation

/// A process as the session mapper sees it; built from the process table, argv without environment.
public struct ProcessEntry: Equatable, Sendable {
  public let pid: Int32
  public let parentPID: Int32
  public let startTime: Date
  public let executablePath: String?
  public let argv: [String]

  public init(pid: Int32, parentPID: Int32, startTime: Date, executablePath: String?, argv: [String]) {
    self.pid = pid
    self.parentPID = parentPID
    self.startTime = startTime
    self.executablePath = executablePath
    self.argv = argv
  }
}

/// One `sessions/<pid>.json` file, keeping only its named fields (brief §4, Secrets): these files
/// can also hold tokens, which are never kept.
public struct SessionRecord: Equatable, Sendable {
  public let pid: Int32
  public let procStart: String
  public let cwd: String?
  public let entrypoint: String?
  public let status: String?
  public let version: String?

  public enum ParseIssue: Error, Equatable, Sendable {
    case notJSON
    case missingFields
  }

  public static func parse(_ data: Data) -> Result<SessionRecord, ParseIssue> {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return .failure(.notJSON)
    }
    guard let pid = (object["pid"] as? NSNumber)?.int32Value, let procStart = object["procStart"] as? String
    else {
      return .failure(.missingFields)
    }
    return .success(
      SessionRecord(
        pid: pid, procStart: procStart, cwd: object["cwd"] as? String,
        entrypoint: object["entrypoint"] as? String,
        status: object["status"] as? String, version: object["version"] as? String))
  }

  public var isDesktopEmbedded: Bool { entrypoint == "claude-desktop" }

  /// Alive when the PID runs and started when the file says: `procStart` is the start time in
  /// UTC, in C `ctime` form ("Sun Dec 13 13:28:32 2026"), so a reused PID does not match.
  public func isAlive(startTime: Date?) -> Bool {
    guard let startTime else { return false }
    return Self.procStartString(startTime) == procStart.trimmingCharacters(in: .whitespaces)
  }

  public static func procStartString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
    return formatter.string(from: date)
  }
}

/// An ordered rule naming Claude processes that have no session file (brief §5, Sessions).
public struct UnmappedRule: Equatable, Sendable {
  public let label: String
  public let exeGlob: String?
  public let argv0Basename: String?
  public let argv1Glob: String?

  public init(label: String, exeGlob: String? = nil, argv0Basename: String? = nil, argv1Glob: String? = nil) {
    self.label = label
    self.exeGlob = exeGlob
    self.argv0Basename = argv0Basename
    self.argv1Glob = argv1Glob
  }

  /// The install layouts crab-mon knows (brief §4, Claude internals: the CLI install layouts).
  public static let builtIn: [UnmappedRule] = [
    UnmappedRule(label: "Claude Code (native)", exeGlob: "*/.local/share/claude/versions/*"),
    UnmappedRule(
      label: "Claude Code (in Desktop)", exeGlob: "*/claude-code*/*/claude.app/Contents/MacOS/claude"),
    UnmappedRule(label: "Claude Code (Homebrew)", exeGlob: "*/Caskroom/claude-code/*"),
    UnmappedRule(label: "Claude Code (npm)", exeGlob: "*/@anthropic-ai/claude-code/bin/*"),
    UnmappedRule(
      label: "Claude Code (npm)", argv0Basename: "node", argv1Glob: "*/@anthropic-ai/claude-code/*"),
    UnmappedRule(label: "Claude Code", argv0Basename: "claude"),
  ]

  public func matches(_ process: ProcessEntry) -> Bool {
    if let exeGlob {
      guard let exe = process.executablePath, fnmatch(exeGlob, exe, 0) == 0 else { return false }
    }
    if let argv0Basename {
      guard let first = process.argv.first, (first as NSString).lastPathComponent == argv0Basename else {
        return false
      }
    }
    if let argv1Glob {
      guard process.argv.count > 1, fnmatch(argv1Glob, process.argv[1], 0) == 0 else { return false }
    }
    return exeGlob != nil || argv0Basename != nil || argv1Glob != nil
  }
}

/// Live sessions mapped to profiles (brief §5, Sessions).
public struct SessionMap: Equatable, Sendable {
  public struct Session: Equatable, Sendable {
    public let pid: Int32
    public let profileID: UUID?
    public let cwd: String?
    public let isDesktopEmbedded: Bool
    public let status: String?
    public let version: String?
  }

  public var sessions: [Session] = []
  /// Claude processes without a session file, counted by rule label.
  public var unmapped: [String: Int] = [:]

  public init() {}

  public func count(for profileID: UUID) -> Int { sessions.filter { $0.profileID == profileID }.count }

  /// - Parameters:
  ///   - recordsByConfigDir: each config dir's parsed session files, keyed by the dir's path.
  ///   - desktopMains: Desktop main-process PID for each profile with a running instance.
  public static func build(
    recordsByConfigDir: [String: [SessionRecord]], processes: [ProcessEntry], profiles: [Profile],
    home: String,
    desktopMains: [UUID: Int32], rules: [UnmappedRule] = UnmappedRule.builtIn
  ) -> SessionMap {
    let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    let mainToProfile = Dictionary(desktopMains.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
    var map = SessionMap()
    var withFile: Set<Int32> = []
    for (dir, records) in recordsByConfigDir {
      let codeProfile = profiles.first { profile in
        guard let code = profile.code else { return false }
        return code.isDefault ? dir == home + "/.claude" : code.path == dir
      }?.id
      for record in records where record.isAlive(startTime: byPID[record.pid]?.startTime) {
        withFile.insert(record.pid)
        let profile =
          record.isDesktopEmbedded
          ? desktopAncestor(record.pid, byPID: byPID).flatMap { mainToProfile[$0] }
          : codeProfile
        map.sessions.append(
          Session(
            pid: record.pid, profileID: profile, cwd: record.cwd, isDesktopEmbedded: record.isDesktopEmbedded,
            status: record.status, version: record.version))
      }
    }
    map.sessions.sort { $0.pid < $1.pid }
    for process in processes where !withFile.contains(process.pid) {
      // A Claude process whose parent is also a Claude process is a helper of that one.
      guard let rule = rules.first(where: { $0.matches(process) }) else { continue }
      if let parent = byPID[process.parentPID], rules.contains(where: { $0.matches(parent) }) { continue }
      map.unmapped[rule.label, default: 0] += 1
    }
    return map
  }

  /// The nearest ancestor that is a Desktop main process, as known from `desktopMains`.
  static func desktopAncestor(_ pid: Int32, byPID: [Int32: ProcessEntry]) -> Int32? {
    var current = byPID[pid]?.parentPID
    var steps = 0
    while let pid = current, pid > 1, steps < 32 {
      guard let process = byPID[pid] else { return nil }
      if process.executablePath?.hasSuffix(".app/Contents/MacOS/Claude") == true { return pid }
      current = process.parentPID
      steps += 1
    }
    return nil
  }
}
