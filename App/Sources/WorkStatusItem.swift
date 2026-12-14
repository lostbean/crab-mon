import AppKit
import CrabMonCore

/// Work status item (brief §5, UI): active worktrees and branches across watched checkouts.
/// plus the processes running inside them. Clicking it opens the popover on the Projects tab.
@MainActor
final class WorkStatusItem: NSObject {
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var shown: (Int, Int, Int)?
  var onClick: (() -> Void)?

  override init() {
    super.init()
    item.autosaveName = "crab-mon.work"
    item.button?.image = NSImage(
      systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Worktrees")
    item.button?.imagePosition = .imageLeading
    item.button?.target = self
    item.button?.action = #selector(clicked)
  }

  func render(worktrees: Int, branches: Int, processes: Int) {
    guard shown.map({ $0 != (worktrees, branches, processes) }) ?? true else { return }
    shown = (worktrees, branches, processes)
    item.button?.title = "\(worktrees)·\(branches)·\(processes)"
    item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular)
    item.button?.toolTip =
      "\(worktrees) active worktrees, \(branches) active branches, \(processes) processes running in them"
  }

  var button: NSStatusBarButton? { item.button }

  func remove() { NSStatusBar.system.removeStatusItem(item) }

  @objc private func clicked() { onClick?() }
}
