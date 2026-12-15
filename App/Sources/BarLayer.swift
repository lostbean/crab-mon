import AppKit

/// A thick horizontal level bar for the menu bar (brief §5, UI): a rounded track that clips a fill
/// growing from the left, so a low level keeps a clean rounded start.
@MainActor
final class BarLayer {
  let layer = CALayer()
  private let fill = CALayer()

  init() {
    layer.masksToBounds = true
    layer.addSublayer(fill)
  }

  /// Places the bar in `frame`, rounded to its height.
  func place(_ frame: CGRect) {
    layer.frame = frame
    layer.cornerRadius = frame.height / 2
    resizeFill()
  }

  private var level: Double = 0

  /// `level` in 0...1; nil leaves the track empty.
  func set(level: Double?, color: CGColor, track: CGColor) {
    self.level = min(max(level ?? 0, 0), 1)
    layer.backgroundColor = track
    fill.backgroundColor = color
    resizeFill()
  }

  private func resizeFill() {
    let bounds = layer.bounds
    fill.frame = CGRect(x: 0, y: 0, width: (bounds.width * level).rounded(), height: bounds.height)
  }
}
