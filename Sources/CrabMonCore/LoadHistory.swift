import Foundation

/// The last five minutes of a load percentage, as the menu bar's moving histogram draws it (brief
/// §5, UI): ten 30 s columns, oldest first, each the peak of its samples, so a short spike stays
/// visible until it scrolls off. A column with no sample is nil: after sleep the gap shows as
/// empty rather than repeating the last value.
public struct LoadHistory: Equatable, Sendable {
  public static let columnCount = 10
  public static let columnSeconds: Double = 30

  /// Column index (time / 30 s) and peak, oldest first, at most `columnCount`.
  private var peaks: [(column: Int, peak: Int)] = []
  public private(set) var latest: Int?

  public init() {}

  /// Adds a sample. `time` is wall-clock seconds, so time asleep counts; a time before the last
  /// column starts the history over.
  public mutating func add(_ percent: Int, at time: Double) {
    let column = Int((time / Self.columnSeconds).rounded(.down))
    latest = percent
    if let last = peaks.last {
      if column < last.column {
        peaks = []
      } else if column == last.column {
        peaks[peaks.count - 1].peak = max(last.peak, percent)
        return
      }
    }
    peaks.append((column, percent))
    peaks.removeAll { $0.column <= column - Self.columnCount }
  }

  /// The columns, oldest first, ending at the newest sample's column.
  public var columns: [Int?] {
    guard let newest = peaks.last?.column else { return Array(repeating: nil, count: Self.columnCount) }
    return ((newest - Self.columnCount + 1)...newest).map { column in
      peaks.first { $0.column == column }?.peak
    }
  }

  public static func == (lhs: LoadHistory, rhs: LoadHistory) -> Bool {
    lhs.latest == rhs.latest && lhs.columns == rhs.columns
  }
}
