import CrabMonCore
import Darwin
import Foundation

/// The current user's processes: pid, parent, start time, executable path and argv.
/// argv comes from KERN_PROCARGS2 through ProcArgs, which drops the environment.
public struct RunningProcess: Sendable {
  public let pid: pid_t
  public let parentPID: pid_t
  public let startTime: Date
  public let name: String
  public let executablePath: String?
  public let args: ProcArgs?
}

public enum ProcessTable {
  /// Processes owned by the current uid (brief nit rob-4-19).
  /// `details: false` skips the executable path and argv, for passes that need only pids.
  public static func currentUser(details: Bool = true) -> [RunningProcess] {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
    var size = 0
    guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [] }
    let count = size / MemoryLayout<kinfo_proc>.stride + 16
    var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
    size = count * MemoryLayout<kinfo_proc>.stride
    guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
    let actual = size / MemoryLayout<kinfo_proc>.stride
    return procs.prefix(actual).map { kp in
      let pid = kp.kp_proc.p_pid
      let start = kp.kp_proc.p_un.__p_starttime
      var comm = kp.kp_proc.p_comm
      let name = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
      return RunningProcess(
        pid: pid, parentPID: kp.kp_eproc.e_ppid,
        startTime: Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1e6),
        name: name, executablePath: details ? executablePath(pid) : nil, args: details ? arguments(pid) : nil)
    }
  }

  public static func name(_ pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 256)
    let length = proc_name(pid, &buffer, UInt32(buffer.count))
    return length > 0 ? String(cString: buffer) : nil
  }

  public static func executablePath(_ pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4096)
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    guard length > 0 else { return nil }
    return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  public static func arguments(_ pid: pid_t) -> ProcArgs? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return nil }
    defer { bytes.withUnsafeMutableBufferPointer { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) } }
    return ProcArgs.parse(Array(bytes.prefix(size)))
  }
}
