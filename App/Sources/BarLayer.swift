import AppKit

/// A thick vertical level bar for the menu bar (brief §5, UI): a rounded track that clips a fill
/// rising from the bottom, so a low level keeps a clean rounded base.
@MainActor
final class BarLayer {
  let layer = CALayer()
  private let fill = CALayer()
  private var level: Double = 0
  private var flipped = false

  init() {
    layer.masksToBounds = true
    layer.addSublayer(fill)
  }

  /// Places the bar in `frame`, rounded to its width. In a flipped view the bottom is at maxY.
  func place(_ frame: CGRect, flipped: Bool) {
    self.flipped = flipped
    layer.frame = frame
    layer.cornerRadius = frame.width / 2
    resizeFill()
  }

  /// `level` in 0...1; nil leaves the track empty.
  func set(level: Double?, color: CGColor, track: CGColor) {
    self.level = min(max(level ?? 0, 0), 1)
    layer.backgroundColor = track
    fill.backgroundColor = color
    resizeFill()
  }

  private func resizeFill() {
    let bounds = layer.bounds
    let height = (bounds.height * level).rounded()
    fill.frame = CGRect(x: 0, y: flipped ? bounds.height - height : 0, width: bounds.width, height: height)
  }
}
