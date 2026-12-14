import AppKit
import CrabMonCore

/// Owns the status items (brief §5, UI). W2: Usage (default profile) and Resources.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var usageItem: UsageStatusItem?
  private var resourcesItem: ResourcesStatusItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    usageItem = UsageStatusItem()
    resourcesItem = ResourcesStatusItem()
  }
}
