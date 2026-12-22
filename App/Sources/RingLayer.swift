import AppKit

/// A level drawn as a ring in the menu bar (brief §5, UI): a faint full circle and, over it, an arc
/// from 12 o'clock clockwise, as long as the level, which a forecast can continue. The menu bar shows no percentages; the exact
/// figures are in the accessibility label and the popover.
///
/// Shape layers redraw only the arc's `strokeEnd` and colors, which keeps an update near 1 ms.
@MainActor
final class RingLayer {
  let layer = CALayer()
  private let track = CAShapeLayer()
  private let forecast = CAShapeLayer()
  private let arc = CAShapeLayer()

  /// - Parameters:
  ///   - radius: to the middle of the stroke.
  ///   - lineWidth: the stroke's width.
  init(radius: CGFloat, lineWidth: CGFloat) {
    for shape in [track, forecast, arc] {
      shape.fillColor = nil
      shape.lineWidth = lineWidth
      shape.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
      layer.addSublayer(shape)
    }
    arc.lineCap = .round
    arc.strokeEnd = 0
    self.radius = radius
  }

  private let radius: CGFloat

  /// Centers the ring on `center` in its superlayer. `flipped` says whether that layer counts y
  /// downwards, so the arc still starts at the top and runs clockwise.
  func place(center: CGPoint, flipped: Bool) {
    let side = 2 * radius + track.lineWidth
    layer.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    let middle = CGPoint(x: side / 2, y: side / 2)
    let path = CGMutablePath()
    if flipped {
      path.addArc(center: middle, radius: radius, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
    } else {
      path.addArc(center: middle, radius: radius, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
    }
    for shape in [track, forecast, arc] {
      shape.frame = layer.bounds
      shape.path = path
    }
  }

  /// Sets the level, 0–1, or nil for no reading (the track alone, dashed), and the colors.
  func set(level: Double?, color: CGColor, track trackColor: CGColor) {
    track.strokeColor = trackColor
    arc.strokeColor = color
    arc.strokeEnd = CGFloat(min(max(level ?? 0, 0), 1))
    track.lineDashPattern = level == nil ? [1.5, 1.5] : nil
  }

  /// Continues the arc to where the level is heading, 0–1; nil shows no forecast. Call after `set`.
  func setForecast(_ end: Double?, color: CGColor) {
    let end = CGFloat(min(max(end ?? 0, 0), 1))
    forecast.isHidden = end <= arc.strokeEnd
    forecast.strokeColor = color
    forecast.strokeStart = arc.strokeEnd
    forecast.strokeEnd = end
  }

  /// The colors for a level in percent: the base color, amber from 80%, red from 95%.
  static func tint(_ percent: Double, base: NSColor) -> NSColor {
    warning(percent) ?? base
  }

  /// Amber from 80%, red from 95%, nil below.
  static func warning(_ percent: Double) -> NSColor? {
    percent >= 95 ? .systemRed : percent >= 80 ? .systemOrange : nil
  }
}
