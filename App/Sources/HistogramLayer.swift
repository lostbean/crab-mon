import AppKit

/// A moving histogram for the menu bar (brief §5, UI): one thin rounded column per 30 s of the last
/// five minutes, newest on the right, each a track that clips a fill rising from the bottom. A
/// column with no sample shows its track alone.
@MainActor
final class HistogramLayer {
  static let columnWidth: CGFloat = 2
  static let columnGap: CGFloat = 0.5
  static var width: CGFloat {
    CGFloat(columnCount) * columnWidth + CGFloat(columnCount - 1) * columnGap
  }
  private static let columnCount = 10

  let layer = CALayer()
  private var tracks: [CALayer] = []
  private var fills: [CALayer] = []
  private var flipped = false
  private var levels: [Double?] = Array(repeating: nil, count: columnCount)

  init() {
    for _ in 0..<Self.columnCount {
      let track = CALayer()
      let fill = CALayer()
      track.masksToBounds = true
      track.cornerRadius = Self.columnWidth / 2
      track.addSublayer(fill)
      layer.addSublayer(track)
      tracks.append(track)
      fills.append(fill)
    }
  }

  /// Places the histogram in `frame`. In a flipped view the bottom is at maxY.
  func place(_ frame: CGRect, flipped: Bool) {
    self.flipped = flipped
    layer.frame = frame
    for (index, track) in tracks.enumerated() {
      track.frame = CGRect(
        x: CGFloat(index) * (Self.columnWidth + Self.columnGap), y: 0, width: Self.columnWidth,
        height: frame.height)
    }
    resizeFills()
  }

  /// `columns` are percentages, oldest first; `color` gives each column's fill from its percentage.
  func set(columns: [Int?], color: (Int) -> CGColor, track: CGColor) {
    for (index, column) in columns.prefix(Self.columnCount).enumerated() {
      levels[index] = column.map { min(max(Double($0) / 100, 0), 1) }
      tracks[index].backgroundColor = track
      fills[index].backgroundColor = column.map(color)
    }
    resizeFills()
  }

  private func resizeFills() {
    for (index, fill) in fills.enumerated() {
      let bounds = tracks[index].bounds
      // Any load at all shows at least one point.
      let height = levels[index].map { $0 > 0 ? max((bounds.height * $0).rounded(), 1) : 0 } ?? 0
      fill.frame = CGRect(x: 0, y: flipped ? bounds.height - height : 0, width: bounds.width, height: height)
    }
  }
}
