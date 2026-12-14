import CrabMonCore
import Foundation

/// The 60 s pass (brief §5, Sessions): reads each config dir's `sessions/*.json` and the current
/// user's process table, then maps sessions to profiles. `.key` files and other fields are never read.
public enum SessionScanner {
  public static func scan(profiles: [Profile], home: String, desktopMains: [UUID: Int32]) -> SessionMap {
    var dirs = Set(
      profiles.compactMap { profile in profile.code.map { $0.isDefault ? home + "/.claude" : $0.path } })
    // Desktop-embedded sessions write into the default dir even when no profile has it.
    dirs.insert(home + "/.claude")
    var records: [String: [SessionRecord]] = [:]
    for dir in dirs {
      let folder = dir + "/sessions"
      let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
      records[dir] = names.filter { $0.hasSuffix(".json") }.compactMap { name in
        guard let data = FileManager.default.contents(atPath: folder + "/" + name) else { return nil }
        return try? SessionRecord.parse(data).get()
      }
    }
    let processes = ProcessTable.currentUser().map {
      ProcessEntry(
        pid: $0.pid, parentPID: $0.parentPID, startTime: $0.startTime, executablePath: $0.executablePath,
        argv: $0.args?.argv ?? [])
    }
    return SessionMap.build(
      recordsByConfigDir: records, processes: processes, profiles: profiles, home: home,
      desktopMains: desktopMains)
  }
}
