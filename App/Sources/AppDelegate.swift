import AppKit
import CrabMonCore

/// Owns the model and the status items (brief §5, UI).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let model = AppModel()
  private let discovery = DiscoveryWindowController()
  private var usageItem: UsageStatusItem?
  private var resourcesItem: ResourcesStatusItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let usageItem = UsageStatusItem(model: model)
    usageItem.onDiscover = { [weak self] in self?.showDiscovery() }
    self.usageItem = usageItem
    resourcesItem = ResourcesStatusItem()
    model.onChange = { [weak usageItem] in usageItem?.render() }
    model.onFirstRun = { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.showDiscovery() } }
    }
    model.start()
  }

  private func showDiscovery() { discovery.show(model: model) }
}
