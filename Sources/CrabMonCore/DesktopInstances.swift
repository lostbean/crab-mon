import Foundation

/// Which profile each running Claude Desktop instance belongs to (brief §5, Launch and switch).
/// Instances are told apart only by their main process's `--user-data-dir` argument.
public enum DesktopInstances {
  public static let bundleID = "com.anthropic.claudefordesktop"
  public static let dataDirFlag = "--user-data-dir"

  public struct Running: Equatable, Sendable {
    public let pid: Int32
    /// nil when the process's argv could not be read.
    public let args: ProcArgs?
    public init(pid: Int32, args: ProcArgs?) {
      self.pid = pid
      self.args = args
    }
  }

  public struct Match: Equatable, Sendable {
    /// Running instance PID per profile.
    public var byProfile: [UUID: Int32] = [:]
    /// Instances whose data dir belongs to no profile, with that data dir.
    public var unassigned: [Int32: String] = [:]
    /// False when any instance's argv could not be read: crab-mon cannot tell whether a profile's
    /// instance is already running, so it must not launch another (brief §5, Launch and switch).
    public var readerHealthy = true

    public init() {}
  }

  /// The data dir an instance runs on: its `--user-data-dir`, else the default dir.
  public static func dataDir(_ args: ProcArgs?, defaultDir: String, home: String) -> String? {
    guard let args else { return nil }
    guard let value = args.flagValue(dataDirFlag), !value.isEmpty else {
      return normalize(defaultDir, home: home)
    }
    return normalize(value, home: home)
  }

  public static func match(_ running: [Running], profiles: [Profile], defaultDir: String, home: String)
    -> Match
  {
    var result = Match()
    let wanted = profiles.compactMap { profile in
      profile.desktop.map { (profile.id, normalize($0.dataDir, home: home)) }
    }
    for instance in running.sorted(by: { $0.pid < $1.pid }) {
      guard let dir = dataDir(instance.args, defaultDir: defaultDir, home: home) else {
        result.readerHealthy = false
        continue
      }
      if let (id, _) = wanted.first(where: { $0.1 == dir }) {
        if result.byProfile[id] == nil { result.byProfile[id] = instance.pid }
      } else {
        result.unassigned[instance.pid] = dir
      }
    }
    return result
  }

  /// One spelling per directory: `~` expanded, relative paths against home, no trailing slash,
  /// symlinks resolved.
  public static func normalize(_ path: String, home: String) -> String {
    var expanded = path
    if expanded == "~" {
      expanded = home
    } else if expanded.hasPrefix("~/") {
      expanded = home + expanded.dropFirst(1)
    } else if !expanded.hasPrefix("/") {
      expanded = home + "/" + expanded
    }
    let standardized = (expanded as NSString).standardizingPath
    return (standardized as NSString).resolvingSymlinksInPath
  }
}
