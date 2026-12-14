import CoreServices
import Foundation

/// One FSEvents stream over the checkouts' common dirs, with 5 s latency (brief §5, Watched
/// checkouts). It reports changed paths; the caller keeps only ref-bearing ones.
public final class RefWatcher: @unchecked Sendable {
  public static let latency: CFTimeInterval = 5

  private var stream: FSEventStreamRef?
  private let queue = DispatchQueue(label: "crab-mon.ref-events", qos: .utility)
  private let onChange: @Sendable ([String]) -> Void

  public init(onChange: @escaping @Sendable ([String]) -> Void) { self.onChange = onChange }

  deinit { stop() }

  public func watch(_ dirs: [String]) {
    stop()
    guard !dirs.isEmpty else { return }
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
      copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
      guard let info else { return }
      let watcher = Unmanaged<RefWatcher>.fromOpaque(info).takeUnretainedValue()
      let array = unsafeBitCast(paths, to: NSArray.self)
      let changed = (0..<count).compactMap { array[$0] as? String }
      watcher.onChange(changed)
    }
    let flags = FSEventStreamCreateFlags(
      kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        | kFSEventStreamCreateFlagNoDefer
        | kFSEventStreamCreateFlagIgnoreSelf)
    guard
      let stream = FSEventStreamCreate(
        nil, callback, &context, dirs as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
        Self.latency,
        flags)
    else { return }
    FSEventStreamSetDispatchQueue(stream, queue)
    FSEventStreamStart(stream)
    self.stream = stream
  }

  public func stop() {
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    self.stream = nil
  }
}
