import AppKit
import Combine
import CrabMonCore
import CrabMonSystem

/// Finds, launches and switches to each profile's Claude Desktop instance, keeps the profile
/// hotkeys registered, and tracks which profile is in front (brief §5, Launch and switch).
@MainActor
final class Switcher: ObservableObject {
  struct DesktopApp: Equatable {
    let url: URL
    let version: String
    let isRunningCopy: Bool
  }

  private let model: AppModel
  private let home = NSHomeDirectory()
  private var defaultDir: String { home + "/Library/Application Support/Claude" }
  private var observers: [NSObjectProtocol] = []
  private var cancellable: AnyCancellable?

  @Published private(set) var match = DesktopInstances.Match()
  @Published private(set) var frontmostProfile: UUID?
  @Published private(set) var desktopApp: DesktopApp?
  @Published private(set) var refusedHotkeys: Set<Hotkey> = []
  /// The last switch that could not be done, with why; shown in the popover.
  @Published var problem: String?
  var onChange: (() -> Void)?

  init(model: AppModel) {
    self.model = model
  }

  func start() {
    let center = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
    ] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
          guard Self.isDesktop(note) else { return }
          MainActor.assumeIsolated { self?.refresh() }
        })
    }
    observers.append(
      center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
        [weak self] note in
        let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
          .processIdentifier
        MainActor.assumeIsolated { self?.activated(pid) }
      })
    // Re-register hotkeys and re-match instances whenever profiles change.
    cancellable = model.objectWillChange.sink { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.profilesChanged() } }
    }
    refresh()
    registerHotkeys()
    activated(NSWorkspace.shared.frontmostApplication?.processIdentifier)
  }

  private nonisolated static func isDesktop(_ note: Notification) -> Bool {
    (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
      == DesktopInstances.bundleID
  }

  // MARK: Instances

  func refresh() {
    let running = NSWorkspace.shared.runningApplications
      .filter { $0.bundleIdentifier == DesktopInstances.bundleID && !$0.isTerminated }
    let instances = running.map {
      DesktopInstances.Running(pid: $0.processIdentifier, args: ProcessTable.arguments($0.processIdentifier))
    }
    let next = DesktopInstances.match(instances, profiles: model.profiles, defaultDir: defaultDir, home: home)
    if next != match { match = next }
    let app = findDesktop(running: running)
    if app != desktopApp { desktopApp = app }
    onChange?()
  }

  /// A running copy first, else the newest installed copy (brief §5, Launch and switch).
  private func findDesktop(running: [NSRunningApplication]) -> DesktopApp? {
    if let url = running.first?.bundleURL {
      return DesktopApp(url: url, version: Self.version(url), isRunningCopy: true)
    }
    let urls = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: DesktopInstances.bundleID)
    guard
      let newest = urls.max(by: {
        Self.version($0).compare(Self.version($1), options: .numeric) == .orderedAscending
      })
    else { return nil }
    return DesktopApp(url: newest, version: Self.version(newest), isRunningCopy: false)
  }

  private static func version(_ url: URL) -> String {
    Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
  }

  private func activated(_ pid: pid_t?) {
    let profile = pid.flatMap { pid in match.byProfile.first { $0.value == pid }?.key }
    let isDesktop =
      pid.map { pid in match.byProfile.values.contains(pid) || match.unassigned[pid] != nil } ?? false
    // Another app in front clears the highlight; an unassigned Desktop instance also clears it.
    let next = isDesktop ? profile : nil
    guard next != frontmostProfile else { return }
    frontmostProfile = next
    onChange?()
  }

  // MARK: Switching

  /// Brings the profile's Desktop instance to the front, launching it when it is not running.
  func switchTo(_ profile: Profile) {
    problem = nil
    guard let desktop = profile.desktop else {
      openTerminal(profile)
      return
    }
    refresh()
    if let pid = match.byProfile[profile.id], let app = NSRunningApplication(processIdentifier: pid) {
      NSApp.activate()
      NSApp.yieldActivation(to: app)
      app.activate(from: .current, options: [.activateAllWindows])
      return
    }
    guard match.readerHealthy else {
      problem =
        "crab-mon can't read which data dir a running Claude Desktop uses, so it won't start another copy. "
        + "Switch to it from the Dock."
      return
    }
    guard let app = desktopApp else {
      problem = "Claude Desktop isn't installed."
      return
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    // The target isn't running, so a new instance is always right, also for the default profile
    // while another instance runs.
    configuration.createsNewApplicationInstance = true
    if !desktop.isDefault { configuration.arguments = [DesktopInstances.dataDirFlag + "=" + desktop.dataDir] }
    // NSWorkspace calls back on a background queue: without @Sendable the closure would inherit the
    // main actor, and Swift stops the app when it runs. The same holds in openTerminal.
    NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) {
      @Sendable [weak self] _, error in
      guard let error else { return }
      let message = error.localizedDescription
      Task { @MainActor [weak self] in self?.problem = "Claude Desktop didn't start: \(message)" }
    }
  }

  /// Writes the profile's `.command` file under crab-mon's folder and opens it with the app chosen
  /// in Settings, or the default app for that type (brief §5, Launch and switch).
  func openTerminal(_ profile: Profile) {
    problem = nil
    guard let code = profile.code else { return }
    let folder = SettingsStore.defaultDirectory.appendingPathComponent("terminals", isDirectory: true)
    let url = folder.appendingPathComponent(profile.id.uuidString + ".command")
    do {
      try FileManager.default.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try Data(TerminalScript.contents(for: code, profileName: profile.name).utf8).write(
        to: url, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
      guard let id = model.terminalApp else {
        NSWorkspace.shared.open(url)
        return
      }
      guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
        problem = "The terminal app chosen in Settings isn't installed; opened with the default app."
        NSWorkspace.shared.open(url)
        return
      }
      NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) {
        @Sendable [weak self] _, error in
        guard let error else { return }
        let message = error.localizedDescription
        Task { @MainActor [weak self] in self?.problem = "The terminal didn't open: \(message)" }
      }
    } catch {
      problem = "The terminal file couldn't be written."
    }
  }

  // MARK: Hotkeys

  private var registeredProfiles: [Profile] = []

  /// Model changes arrive often (each source state, each poll); only a profile change re-matches.
  private func profilesChanged() {
    guard model.profiles != registeredProfiles else { return }
    registerHotkeys()
    refresh()
  }

  private func registerHotkeys() {
    registeredProfiles = model.profiles
    let entries: [(Hotkey, () -> Void)] = model.profiles.compactMap { profile in
      guard let hotkey = profile.hotkey else { return nil }
      let id = profile.id
      return (
        hotkey,
        { [weak self] in
          guard let self, let current = self.model.profiles.first(where: { $0.id == id }) else { return }
          self.switchTo(current)
        }
      )
    }
    refusedHotkeys = Set(HotkeyCenter.shared.register(entries))
  }

  /// Temporarily lifts every hotkey, so a recorder can capture a combination crab-mon already uses.
  func suspendHotkeys() { HotkeyCenter.shared.register([]) }

  func resumeHotkeys() { registerHotkeys() }
}
