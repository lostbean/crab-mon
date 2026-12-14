import AppKit
import CrabMonCore
import CrabMonSystem

/// Usage status item for one account (brief §5, Usage). W2 covers the default profile only.
/// Temporary substitutes, each with its target and removal condition:
/// - the account is the default profile's; target: profiles from discovery; removed in W3;
/// - the opt-in lives in UserDefaults; target: the versioned settings file; removed in W5;
/// - the poll interval is a fixed 5 min with 429 backoff; target: the adaptive cadence; removed in W5.
@MainActor
final class UsageStatusItem: NSObject, NSMenuDelegate {
  private static let optInKey = "usagePolling.defaultProfile"
  private static let baseInterval: TimeInterval = 5 * 60
  private static let staleAfter: TimeInterval = 10 * 60

  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let menu = NSMenu()
  private let client = UsageClient()
  private var reading: UsageReading?
  private var problem: SourceProblem?
  private var interval = baseInterval
  private var timer: Timer?
  private var inFlight = false

  private var pollingOn: Bool {
    get { UserDefaults.standard.bool(forKey: Self.optInKey) }
    set { UserDefaults.standard.set(newValue, forKey: Self.optInKey) }
  }

  override init() {
    super.init()
    item.autosaveName = "crab-mon.usage"
    menu.delegate = self
    item.menu = menu
    render()
    if pollingOn { schedule(after: 0) }
  }

  // MARK: Polling

  private func schedule(after delay: TimeInterval) {
    timer?.invalidate()
    guard pollingOn else { return }
    let timer = Timer(timeInterval: max(delay, 1), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
    timer.tolerance = 10
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func poll() {
    guard pollingOn, !inFlight else { return }
    inFlight = true
    let client = client
    Task { [weak self] in
      let result = await Task.detached(priority: .utility) {
        () async -> Result<UsageReading, SourceProblem> in
        switch CredentialReader.read(.forDefaultProfile) {
        case .failure(let problem): return .failure(problem)
        case .success(let credential): return await client.fetch(credential)
        }
      }.value
      self?.finish(result)
    }
  }

  private func finish(_ result: Result<UsageReading, SourceProblem>) {
    inFlight = false
    switch result {
    case .success(let reading):
      self.reading = reading
      problem = nil
      interval = Self.baseInterval
    case .failure(let problem):
      self.problem = problem
      if problem == .rateLimited || problem == .transient { interval = min(interval * 2, 60 * 60) }
    }
    render()
    schedule(after: interval)
  }

  // MARK: Rendering

  private func render() {
    guard let button = item.button else { return }
    guard pollingOn else {
      button.attributedTitle = NSAttributedString(
        string: "◉ off", attributes: [.foregroundColor: NSColor.secondaryLabelColor])
      return
    }
    let stale = reading.map { Date().timeIntervalSince($0.fetchedAt) > Self.staleAfter } ?? true
    let text: String
    if let weekly = reading?.weekly {
      text = String(format: "◉ %.0f%%", weekly.percent)
    } else {
      text = "◉ –"
    }
    button.attributedTitle = NSAttributedString(
      string: text,
      attributes: [
        .foregroundColor: stale || problem != nil ? NSColor.secondaryLabelColor : NSColor.labelColor
      ])
    button.toolTip = "Weekly usage, default profile"
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.addItem(header("Default profile"))
    if pollingOn {
      if let fiveHour = reading?.fiveHour { menu.addItem(line("5-hour: " + describe(fiveHour))) }
      if let weekly = reading?.weekly { menu.addItem(line("Weekly: " + describe(weekly))) }
      if let opus = reading?.weeklyOpus { menu.addItem(line("Weekly Opus: " + describe(opus))) }
      if let reading { menu.addItem(line("Updated \(relative(reading.fetchedAt))")) }
      if let problem {
        menu.addItem(line("⚠︎ \(problem.label)"))
        menu.addItem(line(problem.nextStep))
      }
      let refresh = NSMenuItem(title: "Refresh now", action: #selector(refreshNow), keyEquivalent: "r")
      refresh.target = self
      menu.addItem(refresh)
      // Fetch on open only when the last reading is older than 5 min (brief §5, Usage).
      if reading.map({ Date().timeIntervalSince($0.fetchedAt) > Self.baseInterval }) ?? true { poll() }
    } else {
      menu.addItem(line(SourceProblem.usageOff.nextStep))
    }
    menu.addItem(.separator())
    let toggle = NSMenuItem(
      title: pollingOn ? "Turn off usage polling" : "Turn on usage polling…",
      action: #selector(togglePolling),
      keyEquivalent: "")
    toggle.target = self
    menu.addItem(toggle)
    menu.addItem(.separator())
    menu.addItem(
      NSMenuItem(title: "Quit crab-mon", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
  }

  @objc private func refreshNow() { poll() }

  @objc private func togglePolling() {
    if pollingOn {
      pollingOn = false
      timer?.invalidate()
      reading = nil
      problem = nil
      render()
      return
    }
    let alert = NSAlert()
    alert.messageText = "Turn on usage polling for this account?"
    alert.informativeText = """
      crab-mon reads this account's Claude Code token from the Keychain and asks Anthropic's usage \
      endpoint, the one Claude Code's /usage uses, for your limits: every 5 minutes while on, up to \
      288 requests a day.

      This endpoint is undocumented. Using a subscription token outside Claude Code may break \
      Anthropic's consumer terms, and the realistic consequence is action against the account. \
      You can turn polling off at any time; with it off, crab-mon sends nothing.
      """
    alert.addButton(withTitle: "Turn On")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate()
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    pollingOn = true
    render()
    poll()
  }

  private func header(_ title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    return item
  }

  private func line(_ title: String) -> NSMenuItem { header(title) }

  private func describe(_ window: UsageReading.Window) -> String {
    let percent = String(format: "%.0f%%", window.percent)
    guard let resets = window.resetsAt else { return percent }
    return "\(percent) · resets \(relative(resets))"
  }

  private func relative(_ date: Date) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    return formatter.localizedString(for: date, relativeTo: Date())
  }
}
