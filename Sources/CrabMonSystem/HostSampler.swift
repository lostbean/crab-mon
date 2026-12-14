import CrabMonCore
import Darwin
import Foundation

/// Reads CPU ticks and VM page counts from Mach host statistics (brief §5, Mac load).
public enum HostSampler {
  public static func cpuTicks() -> CPUTicks? {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(
      MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return nil }
    let t = info.cpu_ticks
    return CPUTicks(
      user: UInt64(t.0), system: UInt64(t.1), idle: UInt64(t.2), nice: UInt64(t.3))
  }

  public static func memoryPages() -> MemoryPages? {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    let result = withUnsafeMutablePointer(to: &stats) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return nil }
    var pageSize: vm_size_t = 0
    host_page_size(mach_host_self(), &pageSize)
    return MemoryPages(
      active: UInt64(stats.active_count), inactive: UInt64(stats.inactive_count),
      wired: UInt64(stats.wire_count), compressed: UInt64(stats.compressor_page_count),
      free: UInt64(stats.free_count), pageSize: UInt64(pageSize))
  }

  public static var physicalMemory: UInt64 { Foundation.ProcessInfo.processInfo.physicalMemory }
}
