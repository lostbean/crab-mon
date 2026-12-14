import AppKit
import CrabMonCore
import CrabMonSystem

/// Owns the model and the status items (brief §5, UI), and decides safe mode at launch
/// (brief §5, Reliability).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let journal = LaunchJournal()
  private let model = AppModel()
  private let discovery = DiscoveryWindowController()
  private let profilesWindow = ProfilesWindowController()
  private lazy var switcher = Switcher(model: model)
  private var usageItem: UsageStatusItem?
  private var resourcesItem: ResourcesStatusItem?
  private var safeModeItem: SafeModeItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let safeMode = journal.begin()
    #if DEBUG
      // Failure injection for the safe-mode exam: launch with `-crabmonCrashOnLaunch YES`.
      if UserDefaults.standard.bool(forKey: "crabmonCrashOnLaunch") { fatalError("injected crash on launch") }
    #endif
    DispatchQueue.main.asyncAfter(deadline: .now() + SafeMode.survivalTime) { [journal] in
      journal.markSurvived()
    }
    if safeMode {
      NSLog("crab-mon started in safe mode after repeated short launches")
      safeModeItem = SafeModeItem(journal: journal)
      return
    }

    let usageItem = UsageStatusItem(model: model, switcher: switcher)
    usageItem.onDiscover = { [weak self] in self?.showDiscovery() }
    usageItem.onProfiles = { [weak self] in self?.showProfiles() }
    self.usageItem = usageItem
    model.onChange = { [weak self] in
      self?.usageItem?.render()
      self?.updateResourcesItem()
    }
    model.onFirstRun = { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.showDiscovery() } }
    }
    model.desktopMains = { [weak self] in self?.switcher.match.byProfile ?? [:] }
    model.frontmostProfile = { [weak self] in self?.switcher.frontmostProfile }
    model.start()
    updateResourcesItem()
    switcher.onChange = { [weak usageItem] in usageItem?.render() }
    switcher.start()
  }

  func applicationWillTerminate(_ notification: Notification) { journal.markCleanExit() }

  private func updateResourcesItem() {
    if model.showResourcesItem, resourcesItem == nil {
      resourcesItem = ResourcesStatusItem()
    } else if !model.showResourcesItem, let item = resourcesItem {
      item.remove()
      resourcesItem = nil
    }
  }

  private func showProfiles() {
    profilesWindow.show(model: model, switcher: switcher) { [weak self] in self?.showDiscovery() }
  }

  private func showDiscovery() { discovery.show(model: model) }
}

/// Safe mode's only item: says why, offers Copy diagnostics, and starts normally on request.
@MainActor
final class SafeModeItem: NSObject {
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let journal: LaunchJournal

  init(journal: LaunchJournal) {
    self.journal = journal
    super.init()
    item.button?.title = "crab-mon: safe mode"
    let menu = NSMenu()
    for line in [
      "crab-mon stopped twice in a row shortly after starting,",
      "so it started in safe mode: it reads and fetches nothing.",
    ] {
      let entry = NSMenuItem(title: line, action: nil, keyEquivalent: "")
      entry.isEnabled = false
      menu.addItem(entry)
    }
    menu.addItem(.separator())
    let copy = NSMenuItem(title: "Copy diagnostics", action: #selector(copyDiagnostics), keyEquivalent: "")
    copy.target = self
    menu.addItem(copy)
    let restart = NSMenuItem(title: "Start normally", action: #selector(startNormally), keyEquivalent: "")
    restart.target = self
    menu.addItem(restart)
    menu.addItem(.separator())
    menu.addItem(
      NSMenuItem(title: "Quit crab-mon", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    item.menu = menu
  }

  @objc private func copyDiagnostics() {
    DiagnosticsBuilder.copy(DiagnosticsBuilder.report(model: nil, switcher: nil, safeMode: true))
  }

  @objc private func startNormally() {
    journal.reset()
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
      DispatchQueue.main.async { NSApp.terminate(nil) }
    }
  }
}
