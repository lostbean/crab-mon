import AppKit
import CrabMonCore

/// Finds whether the menu bar hides crab-mon's item (brief §5, UI: hidden items on notched
/// displays). It checks a few seconds after the item changes, when the screens change, and when the popover
/// opens. It does not poll: other apps' items can push ours out at any time, and that is caught
/// at the next of these moments.
@MainActor
final class NotchWatcher {
  /// The item to check.
  var button: () -> NSStatusBarButton? = { nil }
  /// Called with whether the item is hidden.
  var onCheck: ((Bool) -> Void)?
  private var pending: DispatchWorkItem?
  private var observer: NSObjectProtocol?

  init() {
    observer = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in MainActor.assumeIsolated { self?.scheduleCheck() } }
  }

  /// Waits for the menu bar to lay the item out before checking.
  func scheduleCheck(after seconds: Double = 3) {
    pending?.cancel()
    let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.check() } }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
  }

  func check() {
    onCheck?(Self.isHidden(button()))
  }

  static func isHidden(_ button: NSStatusBarButton?) -> Bool {
    guard let window = button?.window, let screen = window.screen ?? NSScreen.main else { return true }
    return ItemVisibility.isHidden(
      frame: window.frame, screen: screen.frame, rightOfNotch: rightOfNotch(screen))
  }

  /// The menu bar area right of the notch, in global coordinates; nil without a notch.
  private static func rightOfNotch(_ screen: NSScreen) -> CGRect? {
    guard let area = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 else { return nil }
    return screen.frame.contains(area) ? area : area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
  }
}
