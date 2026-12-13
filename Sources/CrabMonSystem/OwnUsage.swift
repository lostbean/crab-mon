import Darwin
import Foundation

/// crab-mon's own CPU time, memory footprint and wakeups, for Diagnostics (brief §5, Diagnostics).
public enum OwnUsage {
  public struct Snapshot: Sendable {
    public let cpuSeconds: Double
    public let footprintBytes: UInt64
    public let wakeups: UInt64
    public let uptime: TimeInterval
  }

  public static func snapshot() -> Snapshot? {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
    let cpu =
      Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6 + Double(usage.ru_stime.tv_sec)
      + Double(usage.ru_stime.tv_usec) / 1e6

    var vm = task_vm_info_data_t()
    var vmCount = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
    let vmResult = withUnsafeMutablePointer(to: &vm) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
      }
    }
    var power = task_power_info_v2()
    var powerCount = mach_msg_type_number_t(
      MemoryLayout<task_power_info_v2>.stride / MemoryLayout<natural_t>.stride)
    let powerResult = withUnsafeMutablePointer(to: &power) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(powerCount)) {
        task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO_V2), $0, &powerCount)
      }
    }
    return Snapshot(
      cpuSeconds: cpu, footprintBytes: vmResult == KERN_SUCCESS ? vm.phys_footprint : 0,
      wakeups: powerResult == KERN_SUCCESS ? power.cpu_energy.task_interrupt_wakeups : 0,
      uptime: ProcessInfo.processInfo.systemUptime)
  }
}
