import Foundation

/// Safe mode (brief §5, Reliability): after 2 launches in a row that ended within 30 s without a
/// clean quit, crab-mon starts with every source off and offers Diagnostics.
public struct LaunchRecord: Codable, Equatable, Sendable {
  public let start: Date
  /// Set once the launch has run 30 s.
  public var survived: Bool
  /// Set when the user quit.
  public var cleanExit: Bool

  public init(start: Date, survived: Bool = false, cleanExit: Bool = false) {
    self.start = start
    self.survived = survived
    self.cleanExit = cleanExit
  }
}

public enum SafeMode {
  public static let survivalTime: TimeInterval = 30
  public static let crashesToTrip = 2
  public static let keep = 10

  /// Decided from the launches before this one.
  public static func shouldEnter(_ history: [LaunchRecord]) -> Bool {
    let recent = history.suffix(crashesToTrip)
    return recent.count == crashesToTrip && recent.allSatisfy { !$0.survived && !$0.cleanExit }
  }

  public static func appending(_ record: LaunchRecord, to history: [LaunchRecord]) -> [LaunchRecord] {
    Array((history + [record]).suffix(keep))
  }
}
