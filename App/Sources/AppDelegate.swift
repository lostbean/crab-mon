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
  private var safeModeItem: SafeModeItem?
  private lazy var projects = ProjectsModel(settings: model)
  private var workItem: WorkStatusItem?
  private let notch = NotchWatcher()
  private let notifier = WarningNotifier()
  private let updater = Updater()
  private var offeredMerge = false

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

    let usageItem = UsageStatusItem(model: model, switcher: switcher, projects: projects)
    usageItem.onDiscover = { [weak self] in self?.showDiscovery() }
    usageItem.onProfiles = { [weak self] in self?.showProfiles() }
    usageItem.onOpen = { [weak self] in self?.notch.check() }
    if Updater.isAvailable { usageItem.onCheckUpdates = { [weak self] in self?.updater.checkNow() } }
    self.usageItem = usageItem
    model.onChange = { [weak self] in
      self?.usageItem?.render()
      self?.updateResourcesItem()
      self?.projects.settingsChanged()
      self?.updateWorkItem()
      self?.releaseSettingsChanged()
    }
    projects.onChange = { [weak self] in
      self?.updateWorkItem()
      if self?.model.mergeItems == true { self?.usageItem?.render() }
    }
    notch.buttons = { [weak self] in
      guard let self else { return [] }
      return [self.usageItem?.button]
        + [self.workItem?.button].filter { $0 != nil }
    }
    notch.onCheck = { [weak self] hidden, usageHidden in
      self?.itemsChecked(hidden: hidden, usageHidden: usageHidden)
    }
    model.onFirstRun = { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.showDiscovery() } }
    }
    model.desktopMains = { [weak self] in self?.switcher.match.byProfile ?? [:] }
    model.frontmostProfile = { [weak self] in self?.switcher.frontmostProfile }
    model.start()
    updateResourcesItem()
    projects.settingsChanged()
    releaseSettingsChanged()
    notch.scheduleCheck()
    switcher.onChange = { [weak usageItem] in usageItem?.render() }
    switcher.start()
    #if DEBUG
      // For visual checks: launch with `-crabmonOpenTab projects` to open the popover on that tab.
      if let name = UserDefaults.standard.string(forKey: "crabmonOpenTab"),
        let tab = PopoverView.Tab.allCases.first(where: { $0.rawValue.lowercased() == name })
      {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
          MainActor.assumeIsolated { self?.usageItem?.toggle(anchor: self?.usageItem?.button, tab: tab) }
        }
        if let name = UserDefaults.standard.string(forKey: "crabmonExpand") {
          DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            MainActor.assumeIsolated {
              guard let self, let checkout = self.projects.checkouts.first(where: { $0.name == name }) else {
                return
              }
              self.projects.toggle(checkout)
            }
          }
        }
        if let path = UserDefaults.standard.string(forKey: "crabmonSnapshot") {
          DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
            MainActor.assumeIsolated { self?.usageItem?.snapshot(to: path) }
          }
        }
      }
    #endif
  }

  func applicationWillTerminate(_ notification: Notification) { journal.markCleanExit() }

  /// CPU and memory are part of the Usage item (the user's call in W8), shown while the setting is on.
  private func updateResourcesItem() { usageItem?.showResources(model.showResourcesItem) }

  private func releaseSettingsChanged() {
    notifier.update(model: model)
    updater.apply(checks: model.checkForUpdates)
  }

  /// Offers, once per launch, to merge the items or notify of warnings when the Usage item itself
  /// is hidden: then the popover, and its banner, cannot be reached.
  private func itemsChecked(hidden: Int, usageHidden: Bool) {
    if model.hiddenItems != hidden {
      model.hiddenItems = hidden
      NSLog(
        "%@",
        "crab-mon: \(hidden) status items hidden, usage item hidden: \(usageHidden), at \(usageItem?.button?.window?.frame ?? .zero)"
      )
    }
    guard usageHidden, !offeredMerge, !model.notchOfferDismissed else { return }
    offeredMerge = true
    let alert = NSAlert()
    alert.messageText = "The menu bar is hiding crab-mon"
    alert.informativeText =
      "\(hidden == 1 ? "One of crab-mon's items doesn't" : "\(hidden) of crab-mon's items don't") fit "
      + "next to the notch. Merge them into one item, or get a notification when a warning opens."
    let merge = !model.mergeItems
    if merge { alert.addButton(withTitle: "Merge into one item") }
    alert.addButton(withTitle: "Notify me of warnings")
    alert.addButton(withTitle: "Not now")
    NSApp.activate()
    switch (alert.runModal(), merge) {
    case (.alertFirstButtonReturn, true): model.mergeItems = true
    case (.alertFirstButtonReturn, false), (.alertSecondButtonReturn, true): model.notifyWarnings = true
    default: model.notchOfferDismissed = true
    }
  }

  /// Shown while the setting is on and at least one folder is watched.
  private func updateWorkItem() {
    let wanted = model.showWorkItem && !model.file.watchedFolders.isEmpty && !model.mergeItems
    if wanted, workItem == nil {
      let item = WorkStatusItem()
      item.onClick = { [weak self, weak item] in self?.usageItem?.toggle(anchor: item?.button, tab: .projects)
      }
      workItem = item
      notch.scheduleCheck()
    } else if !wanted, let item = workItem {
      item.remove()
      workItem = nil
      notch.scheduleCheck()
    }
    let totals = projects.totals
    workItem?.render(worktrees: totals.worktrees, branches: totals.branches, processes: totals.processes)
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
