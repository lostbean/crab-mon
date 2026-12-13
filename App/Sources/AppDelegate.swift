import AppKit
import CrabMonCore

/// Owns the status items. W0: one placeholder item proving the app shell runs.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var statusItem: NSStatusItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.title = "crab"
    item.button?.toolTip = "crab-mon \(CrabMonCore.version)"
    let menu = NSMenu()
    menu.addItem(
      NSMenuItem(title: "Quit crab-mon", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    item.menu = menu
    statusItem = item
  }
}
