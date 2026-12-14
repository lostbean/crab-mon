import CoreGraphics

/// Whether a status item can be seen (brief §5, UI: hidden items on notched displays).
/// macOS hides status items that do not fit right of the notch, under the notch or off the screen.
/// Geometry decides, not window occlusion, which also reports "hidden" while a full-screen app hides
/// the whole menu bar.
public enum ItemVisibility {
  /// - Parameters:
  ///   - frame: the item's window frame in screen coordinates; nil when it has no window.
  ///   - screen: the frame of the screen whose menu bar holds the item.
  ///   - rightOfNotch: the menu bar area right of the notch, nil on a screen without one.
  public static func isHidden(frame: CGRect?, screen: CGRect, rightOfNotch: CGRect?) -> Bool {
    guard let frame, frame.width > 0 else { return true }
    guard screen.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return true }
    if let rightOfNotch, frame.minX < rightOfNotch.minX { return true }
    return false
  }
}
