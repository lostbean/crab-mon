import Darwin
import Foundation

/// Runs a child process in its own process group with a deadline (brief §4, Isolation).
/// On timeout the whole group is killed, so grandchildren never outlive the deadline.
/// Output is kept in memory only; callers decide what to keep.
public enum ProcessRunner {
  public enum Outcome: Equatable, Sendable {
    case exited(Int32)
    case signaled(Int32)
    case timedOut
    case spawnFailed(Int32)
    case cancelled
  }

  /// Cancels runs that carry it: their process group is killed at the next 5 ms check
  /// (brief §5, Isolation: killed on popover close or quit).
  public final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    public init() {}

    public func cancel() { lock.withLock { flag = true } }
    public var isCancelled: Bool { lock.withLock { flag } }
  }

  public struct Result: Sendable {
    public let outcome: Outcome
    public let stdout: Data
    public let stderr: Data
    public let elapsed: TimeInterval
  }

  private static let liveLock = NSLock()
  nonisolated(unsafe) private static var live: Set<pid_t> = []

  /// Children spawned and not yet reaped, for Diagnostics; empty between runs (zero leaked children).
  public static var liveChildren: [pid_t] { liveLock.withLock { live.sorted() } }

  /// `environment` replaces the child's whole environment; the default is a bare PATH. `directory`
  /// is where the child starts; nil keeps crab-mon's.
  public static func run(
    _ executable: String, _ arguments: [String], timeout: TimeInterval,
    environment: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"], directory: String? = nil,
    cancel: CancelToken? = nil
  ) -> Result {
    if cancel?.isCancelled == true {
      return Result(outcome: .cancelled, stdout: Data(), stderr: Data(), elapsed: 0)
    }
    let start = Date()
    var outPipe: [Int32] = [0, 0]
    var errPipe: [Int32] = [0, 0]
    guard pipe(&outPipe) == 0, pipe(&errPipe) == 0 else {
      return Result(outcome: .spawnFailed(errno), stdout: Data(), stderr: Data(), elapsed: 0)
    }

    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    if let directory { posix_spawn_file_actions_addchdir_np(&actions, directory) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
    posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
    for fd in [outPipe[0], outPipe[1], errPipe[0], errPipe[1]] {
      posix_spawn_file_actions_addclose(&actions, fd)
    }

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
    posix_spawnattr_setpgroup(&attributes, 0)

    let argv = ([executable] + arguments).map { strdup($0) } + [nil]
    defer { for pointer in argv { free(pointer) } }
    let envp: [UnsafeMutablePointer<CChar>?] =
      environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { for pointer in envp { free(pointer) } }

    var pid: pid_t = 0
    let spawnError = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
    close(outPipe[1])
    close(errPipe[1])
    guard spawnError == 0 else {
      close(outPipe[0])
      close(errPipe[0])
      return Result(outcome: .spawnFailed(spawnError), stdout: Data(), stderr: Data(), elapsed: 0)
    }

    liveLock.withLock { _ = live.insert(pid) }
    defer { liveLock.withLock { _ = live.remove(pid) } }

    let stdoutBox = DataBox()
    let stderrBox = DataBox()
    // Dedicated threads, not the shared dispatch pool: when the pool is busy (many git runs at
    // once) a pooled read could start late, and output would be lost.
    let readers = DispatchGroup()
    for (fd, box) in [(outPipe[0], stdoutBox), (errPipe[0], stderrBox)] {
      readers.enter()
      let thread = Thread {
        box.data = FileHandle(fileDescriptor: fd, closeOnDealloc: true).readDataToEndOfFile()
        readers.leave()
      }
      thread.qualityOfService = .utility
      thread.start()
    }

    var status: Int32 = 0
    var outcome: Outcome?
    // The uptime clock: a wall-clock change can't stretch or cut the deadline.
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while outcome == nil {
      let waited = waitpid(pid, &status, WNOHANG)
      if waited == pid {
        outcome = decode(status)
      } else if waited < 0 && errno != EINTR {
        outcome = .spawnFailed(errno)
      } else if ProcessInfo.processInfo.systemUptime >= deadline {
        killpg(pid, SIGKILL)
        _ = waitpid(pid, &status, 0)
        outcome = .timedOut
      } else if cancel?.isCancelled == true {
        killpg(pid, SIGKILL)
        _ = waitpid(pid, &status, 0)
        outcome = .cancelled
      } else {
        usleep(5_000)
      }
    }
    // Kill anything left in the group (grandchildren holding the pipes open), then drain.
    killpg(pid, SIGKILL)
    // The group is dead, so the pipes close and the reads end; a read still open after 5 s means
    // the output is incomplete, which is reported as a timeout, never as success.
    if readers.wait(timeout: .now() + 5) == .timedOut, case .exited = outcome { outcome = .timedOut }
    return Result(
      outcome: outcome ?? .timedOut, stdout: stdoutBox.data, stderr: stderrBox.data,
      elapsed: Date().timeIntervalSince(start))
  }

  private static func decode(_ status: Int32) -> Outcome {
    let signal = status & 0x7f
    return signal == 0 ? .exited((status >> 8) & 0xff) : .signaled(signal)
  }
}

private final class DataBox: @unchecked Sendable {
  var data = Data()
}
