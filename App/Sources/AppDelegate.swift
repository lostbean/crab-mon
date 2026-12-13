import AppKit
import CrabMonCore

/// Owns the model and the status items (brief §5, UI).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let model = AppModel()
  private let discovery = DiscoveryWindowController()
  private let profilesWindow = ProfilesWindowController()
  private lazy var switcher = Switcher(model: model)
  private var usageItem: UsageStatusItem?
  private var resourcesItem: ResourcesStatusItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let usageItem = UsageStatusItem(model: model, switcher: switcher)
    usageItem.onDiscover = { [weak self] in self?.showDiscovery() }
    usageItem.onProfiles = { [weak self] in self?.showProfiles() }
    self.usageItem = usageItem
    resourcesItem = ResourcesStatusItem()
    model.onChange = { [weak usageItem] in usageItem?.render() }
    model.onFirstRun = { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.showDiscovery() } }
    }
    model.desktopMains = { [weak self] in self?.switcher.match.byProfile ?? [:] }
    model.frontmostProfile = { [weak self] in self?.switcher.frontmostProfile }
    model.start()
    switcher.onChange = { [weak usageItem] in usageItem?.render() }
    switcher.start()
  }

  private func showProfiles() {
    profilesWindow.show(model: model, switcher: switcher) { [weak self] in self?.showDiscovery() }
  }

  private func showDiscovery() { discovery.show(model: model) }
}
