import Foundation

/// Each source's current state and its last 20 transitions, for Diagnostics (brief §5, Diagnostics).
public struct SourceLog: Equatable, Sendable {
  public struct Entry: Equatable, Sendable {
    public let at: Date
    public let state: String
  }

  public static let keep = 20
  public private(set) var entries: [String: [Entry]] = [:]

  public init() {}

  /// Records a state only when it differs from the source's current one.
  public mutating func record(_ source: String, _ state: String, at: Date = Date()) {
    var list = entries[source] ?? []
    guard list.last?.state != state else { return }
    list.append(Entry(at: at, state: state))
    if list.count > Self.keep { list.removeFirst(list.count - Self.keep) }
    entries[source] = list
  }

  public func current(_ source: String) -> String? { entries[source]?.last?.state }
}
