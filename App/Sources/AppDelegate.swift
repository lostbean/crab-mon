import AppKit
import CrabMonCore
import CrabMonSystem

/// Owns the model and the status item (brief §5, UI), and decides safe mode at launch
/// (brief §5, Reliability).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let journal = LaunchJournal()
  private let model = AppModel()
  private let discovery = DiscoveryWindowController()
  private let settingsWindow = SettingsWindowController()
  private lazy var switcher = Switcher(model: model)
  private var usageItem: UsageStatusItem?
  private var safeModeItem: SafeModeItem?
  private lazy var projects = ProjectsModel(settings: model)
  private let notch = NotchWatcher()
  private let notifier = WarningNotifier()
  private let updater = Updater()
  private var offeredNotify = false
  private var lastHidden: Bool?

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
    usageItem.onSettings = { [weak self] in self?.showSettings() }
    usageItem.onEditProfiles = { [weak self] in self?.showSettings(tab: .profiles) }
    usageItem.onOpen = { [weak self] in self?.notch.check() }
    self.usageItem = usageItem
    model.onChange = { [weak self] in
      self?.usageItem?.render()
      self?.updateResourcesItem()
      self?.projects.settingsChanged()
      self?.releaseSettingsChanged()
    }
    notch.button = { [weak self] in self?.usageItem?.button }
    notch.onCheck = { [weak self] hidden in self?.itemChecked(hidden: hidden) }
    model.onFirstRun = { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.showDiscovery() } }
    }
    model.desktopMains = { [weak self] in self?.switcher.match.byProfile ?? [:] }
    model.frontmostProfile = { [weak self] in self?.switcher.frontmostProfile }
    #if DEBUG
      // `-crabmonAppearance dark` or `light` fixes the look of windows and the item, for screenshots.
      if let name = UserDefaults.standard.string(forKey: "crabmonAppearance") {
        let appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        usageItem.button?.appearance = appearance
      }
      if UserDefaults.standard.bool(forKey: "crabmonDemo") {
        model.startDemo(folder: UserDefaults.standard.string(forKey: "crabmonDemoFolder"))
      } else {
        model.start()
      }
    #else
      model.start()
    #endif
    updateResourcesItem()
    projects.settingsChanged()
    releaseSettingsChanged()
    notch.scheduleCheck()
    switcher.onChange = { [weak usageItem] in usageItem?.render() }
    switcher.start()
    #if DEBUG
      // For visual checks: `-crabmonOpenSettings general` opens Settings on that tab; with
      // `-crabmonSnapshot <png>` its window is written there after 6 s.
      if let name = UserDefaults.standard.string(forKey: "crabmonOpenSettings"),
        let tab = SettingsWindowController.Tab.allCases.first(where: { $0.title.lowercased() == name })
      {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
          MainActor.assumeIsolated { self?.showSettings(tab: tab) }
        }
        if let path = UserDefaults.standard.string(forKey: "crabmonSnapshot") {
          DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            MainActor.assumeIsolated { self?.settingsWindow.snapshot(to: path) }
          }
        }
      }
      // For visual checks: launch with `-crabmonOpenTab projects` to open the popover on that tab.
      if let name = UserDefaults.standard.string(forKey: "crabmonOpenTab"),
        let tab = PopoverView.Tab.allCases.first(where: { $0.rawValue.lowercased() == name })
      {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
          MainActor.assumeIsolated {
            // `-crabmonWindowed YES` shows the dropdown's content in a plain window instead.
            if UserDefaults.standard.bool(forKey: "crabmonWindowed") {
              self?.usageItem?.showInWindow(tab: tab)
            } else {
              self?.usageItem?.toggle(anchor: self?.usageItem?.button, tab: tab)
            }
          }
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
            MainActor.assumeIsolated {
              if UserDefaults.standard.bool(forKey: "crabmonWindowed") {
                self?.usageItem?.snapshotWindow(to: path)
              } else {
                self?.usageItem?.snapshot(to: path)
              }
            }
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

  /// Offers, once per launch, warning notifications when the menu bar hides the item: then the
  /// popover cannot be reached.
  private func itemChecked(hidden: Bool) {
    if lastHidden != hidden {
      lastHidden = hidden
      NSLog("%@", "crab-mon: item hidden: \(hidden), at \(usageItem?.button?.window?.frame ?? .zero)")
    }
    guard hidden, !offeredNotify, !model.notifyWarnings, !model.notchOfferDismissed else { return }
    offeredNotify = true
    let alert = NSAlert()
    alert.messageText = "The menu bar is hiding crab-mon"
    alert.informativeText =
      "crab-mon's item doesn't fit next to the notch. Get a notification when a warning opens, or "
      + "make room by removing other menu bar items."
    alert.addButton(withTitle: "Notify me of warnings")
    alert.addButton(withTitle: "Not now")
    NSApp.activate()
    if alert.runModal() == .alertFirstButtonReturn {
      model.notifyWarnings = true
    } else {
      model.notchOfferDismissed = true
    }
  }

  private func showSettings(tab: SettingsWindowController.Tab? = nil) {
    let check: (() -> Void)? = Updater.isAvailable ? { [weak self] in self?.updater.checkNow() } : nil
    settingsWindow.show(model: model, switcher: switcher, checkUpdates: check, tab: tab) { [weak self] in
      self?.showDiscovery()
    }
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
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
      @Sendable _, _ in
      // NSWorkspace calls back on a background queue, so this must not inherit the main actor.
      Task { @MainActor in NSApp.terminate(nil) }
    }
  }
}
