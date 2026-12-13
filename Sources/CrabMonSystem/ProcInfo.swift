import CrabMonCore
import Darwin
import Foundation

/// libproc readers for W7 (brief §5, Processes and ports): a process's working directory and its
/// listening TCP sockets. Only the current user's processes are asked; others are refused anyway.
public enum ProcInfo {
  public static func cwd(_ pid: pid_t) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) {
      String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
    return path.isEmpty ? nil : path
  }

  /// The process's TCP sockets in LISTEN state.
  public static func listeners(_ pid: pid_t) -> [Listener] {
    let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard needed > 0 else { return [] }
    let count = Int(needed) / MemoryLayout<proc_fdinfo>.stride + 8
    var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
    let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(count * MemoryLayout<proc_fdinfo>.stride))
    guard got > 0 else { return [] }
    var result: [Listener] = []
    for fd in fds.prefix(Int(got) / MemoryLayout<proc_fdinfo>.stride)
    where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
      var info = socket_fdinfo()
      let size = Int32(MemoryLayout<socket_fdinfo>.size)
      guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
        info.psi.soi_kind == Int32(SOCKINFO_TCP)
      else { continue }
      let tcp = info.psi.soi_proto.pri_tcp
      guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
      let ini = tcp.tcpsi_ini
      let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_lport)))
      let isV6 = (ini.insi_vflag & UInt8(INI_IPV6)) != 0
      result.append(Listener(pid: pid, port: port, address: address(ini, v6: isV6), isIPv6: isV6))
    }
    return result
  }

  private static func address(_ ini: in_sockinfo, v6: Bool) -> String {
    var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
    if v6 {
      var addr = ini.insi_laddr.ina_6
      inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count))
    } else {
      var addr = ini.insi_laddr.ina_46.i46a_addr4
      inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count))
    }
    return String(cString: buffer)
  }
}

/// The 60 s pass (brief §5, Processes and ports): the current user's processes with their cwd,
/// tied to watched worktrees, and every listening TCP socket they hold. argv is read only for
/// processes inside a worktree, to tell Claude from plain node.
public enum WorkScanner {
  /// `ports: false` for the 60 s pass; ports are read when the Ports tab opens or refreshes.
  public static func scan(worktrees: [String], ports: Bool = true) -> WorkProcesses {
    var result = WorkProcesses()
    for process in ProcessTable.currentUser(details: false) {
      if ports { result.listeners += ProcInfo.listeners(process.pid) }
      guard !worktrees.isEmpty, let cwd = ProcInfo.cwd(process.pid),
        let worktree = WorktreeSessions.owner(of: cwd, among: worktrees)
      else {
        continue
      }
      let args = ProcessTable.arguments(process.pid)
      let kind = ProcessKind.classify(
        executable: ProcessTable.executablePath(process.pid), argv: args?.argv ?? [process.name])
      result.processes.append(
        WorkProcesses.Entry(
          pid: process.pid, name: ProcessTable.name(process.pid) ?? process.name, kind: kind, cwd: cwd,
          worktree: worktree))
    }
    for listener in result.listeners where result.entry(listener.pid) == nil {
      // Listeners outside watched worktrees still name their process.
      let name = ProcessTable.name(listener.pid) ?? "?"
      result.processes.append(
        WorkProcesses.Entry(
          pid: listener.pid, name: name,
          kind: ProcessKind.classify(executable: ProcessTable.executablePath(listener.pid), argv: [name]),
          cwd: ProcInfo.cwd(listener.pid), worktree: nil))
    }
    return result
  }
}
