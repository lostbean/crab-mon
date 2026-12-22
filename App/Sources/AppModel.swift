import AppKit
import Combine
import CrabMonCore
import CrabMonSystem
import Network

/// The app's state: profiles, their account status, and usage per opted-in account.
/// Everything the status item shows comes from here.
@MainActor
final class AppModel: ObservableObject {
  static let colors: [NSColor] = [
    .systemBlue, .systemOrange, .systemGreen, .systemPink, .systemPurple, .systemTeal,
  ]

  struct UsageState {
    var reading: UsageReading?
    var problem: SourceProblem?
    var backoffSteps = 0
    var due: DispatchWorkItem?
    /// 5-hour readings of the last hour, for the pace fit; cleared when the window resets.
    var fiveHourSamples: [Pace.Sample] = []
    var inFlight = false
    /// The last time Claude Code was asked to renew this login; tried at most once an hour.
    var renewalTried: Date?
  }

  private let store = SettingsStore()
  private let watcher = AccountWatcher()
  private let watchQueue = DispatchQueue(label: "crab-mon.account-watch", qos: .utility)
  private let client = UsageClient()
  private let rateLimits = RateLimitStore()
  /// Waits after a 429, by account ID. Kept apart from `usage`, which is dropped when polling is
  /// turned off, so turning it on again doesn't ask early.
  private var holds: [String: RateLimitHold] = [:]
  private var tick: Timer?
  private var sessionTick: Timer?
  private let sessionQueue = DispatchQueue(label: "crab-mon.sessions", qos: .utility)
  private let pathMonitor = NWPathMonitor()
  private var wakeObserver: NSObjectProtocol?
  /// Per-source start time of a pass still running, for the deadline (brief §5, Isolation).
  private var running: [String: Date] = [:]
  static let sourceDeadline: TimeInterval = 10

  /// Desktop main process per profile, from the switcher; used to map embedded sessions.
  var desktopMains: () -> [UUID: Int32] = { [:] }
  /// The profile in front, from the switcher; its account polls at the active rate.
  var frontmostProfile: () -> UUID? = { nil }
  @Published private(set) var sessions = SessionMap()
  @Published private(set) var log = SourceLog()
  @Published private(set) var offline = false
  /// The default state file's account over time, for Diagnostics; last 20 changes.
  private(set) var defaultAccountHistory: [(Date, AccountID?)] = []

  private(set) var file = SettingsFile()
  /// Set when the settings file exists but cannot be used; crab-mon then writes nothing to it.
  private(set) var storeProblem: String?
  private(set) var statuses: [UUID: AccountWatcher.ProfileStatus] = [:]
  private(set) var usage: [AccountID: UsageState] = [:]
  var onChange: (() -> Void)?
  var onFirstRun: (() -> Void)?
  /// Set by the debug demo: nothing is fetched or written.
  private var demo = false

  func start() {
    switch store.load() {
    case .firstRun: onFirstRun?()
    case .loaded(let file):
      self.file = file
      migrateW2OptIn()
    case .unusable(let reason): storeProblem = reason
    }
    record("settings", storeProblem ?? "ok")
    let tick = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.check()
        self?.checkStaleness()
      }
    }
    tick.tolerance = 1
    RunLoop.main.add(tick, forMode: .common)
    self.tick = tick
    check()
    let sessionTick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.scanSessions() }
    }
    sessionTick.tolerance = 10
    RunLoop.main.add(sessionTick, forMode: .common)
    self.sessionTick = sessionTick
    scanSessions()
    pathMonitor.pathUpdateHandler = { [weak self] path in
      let online = path.status == .satisfied
      Task { @MainActor in self?.networkChanged(online: online) }
    }
    pathMonitor.start(queue: DispatchQueue(label: "crab-mon.network", qos: .utility))
    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.rescheduleAllWithJitter() }
    }
    holds = rateLimits.read()
    for account in pollingAccounts { schedule(account, after: 0) }
  }

  /// Records a source state. Writing `log` fires objectWillChange even for no change, so the
  /// same state is skipped here, keeping the steady 5 s tick from redrawing anything.
  private func record(_ source: String, _ state: String) {
    guard log.current(source) != state else { return }
    log.record(source, state)
  }

  // MARK: Settings

  var idlePollMinutes: Int {
    get { file.idlePollMinutes }
    set {
      file.idlePollMinutes = min(
        max(newValue, PollCadence.idleRange.lowerBound), PollCadence.idleRange.upperBound)
      save()
      for account in pollingAccounts { reschedule(account) }
      notify()
    }
  }

  func setWatchedFolders(_ folders: [WatchedFolder]) {
    file.watchedFolders = folders
    save()
    notify()
  }

  var gitPath: String {
    get { file.gitPath ?? "" }
    set {
      let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      file.gitPath = trimmed.isEmpty ? nil : trimmed
      save()
      notify()
    }
  }

  var activeDays: Int {
    get { file.activeDays }
    set {
      file.activeDays = min(max(newValue, 1), 90)
      save()
      notify()
    }
  }

  /// Bundle ID of the app that opens profile terminals; nil uses the default for `.command` files.
  var terminalApp: String? {
    get { file.terminalApp }
    set {
      file.terminalApp = newValue
      save()
      notify()
    }
  }

  var notifyWarnings: Bool {
    get { file.notifyWarnings }
    set {
      file.notifyWarnings = newValue
      save()
      notify()
    }
  }

  /// Has Claude Code renew an expired login; turning it on tries at once.
  var renewLogins: Bool {
    get { file.renewLogins }
    set {
      file.renewLogins = newValue
      save()
      if newValue {
        for account in pollingAccounts {
          usage[account]?.renewalTried = nil
          schedule(account, after: 0)
        }
      }
      notify()
    }
  }

  var checkForUpdates: Bool {
    get { file.checkForUpdates }
    set {
      file.checkForUpdates = newValue
      save()
      notify()
    }
  }

  var notchOfferDismissed: Bool {
    get { file.notchOfferDismissed }
    set {
      file.notchOfferDismissed = newValue
      save()
      notify()
    }
  }

  var showResourcesItem: Bool {
    get { file.showResourcesItem }
    set {
      file.showResourcesItem = newValue
      save()
      notify()
    }
  }

  // MARK: Sources

  /// Runs one pass of a source on its own queue. A pass still running past the deadline marks the
  /// source timed out, and no new pass starts until it returns (brief §5, Isolation).
  private func runSource<T: Sendable>(
    _ name: String, on queue: DispatchQueue, _ work: @escaping @Sendable () -> T,
    apply: @escaping @MainActor (T) -> Void
  ) {
    if let started = running[name] {
      if Date().timeIntervalSince(started) > Self.sourceDeadline { record(name, "timed out") }
      return
    }
    running[name] = Date()
    queue.async {
      let result = work()
      Task { @MainActor [weak self] in
        self?.running[name] = nil
        apply(result)
      }
    }
  }

  private func scanSessions() {
    let profiles = file.profiles
    let home = NSHomeDirectory()
    let mains = desktopMains()
    let work: @Sendable () -> SessionMap = {
      SessionScanner.scan(profiles: profiles, home: home, desktopMains: mains)
    }
    runSource("sessions", on: sessionQueue, work) { [weak self] map in
      guard let self else { return }
      self.record("sessions", "ok")
      if map != self.sessions {
        self.sessions = map
        for account in self.pollingAccounts { self.reschedule(account) }
        self.notify()
      }
    }
  }

  /// Polls at the active rate while the account has a live session or its profile is in front.
  func isActive(_ account: AccountID) -> Bool {
    let ids = Set(profiles(on: account).map(\.id))
    if let front = frontmostProfile(), ids.contains(front) { return true }
    return sessions.sessions.contains { $0.profileID.map(ids.contains) ?? false }
  }

  private func networkChanged(online: Bool) {
    guard offline == online else { return }
    offline = !online
    record("network", online ? "online" : "offline")
    if online {
      rescheduleAllWithJitter()
    } else {
      for account in pollingAccounts {
        usage[account]?.due?.cancel()
        usage[account]?.problem = .offline
      }
    }
    notify()
  }

  private func rescheduleAllWithJitter() {
    for account in pollingAccounts { schedule(account, after: PollCadence.jitter(Double.random(in: 0...1))) }
  }

  // MARK: Profiles

  var profiles: [Profile] { file.profiles }

  /// The account's name as shown: the names of the profiles that expect it, joined with "+". An
  /// account no profile expects, such as a sign-in to the wrong account, keeps the name discovery
  /// gave it; two such names that collide are told apart by the ID's last digits.
  func label(_ id: AccountID) -> String {
    let names = profiles(on: id).map(\.name)
    if !names.isEmpty { return names.joined(separator: " + ") }
    let base = file.label(for: id)
    let shared = file.accountLabels.contains { $0.key != id.raw && $0.value == base }
    return shared ? "\(base) (…\(id.raw.suffix(4)))" : base
  }

  func profiles(on account: AccountID) -> [Profile] { profiles.filter { $0.expectedAccount == account } }

  var profilesWithoutAccount: [Profile] { profiles.filter { $0.expectedAccount == nil } }

  /// Every account a profile expects, in profile order; usage is possible only for some.
  var accounts: [AccountID] {
    var seen: Set<AccountID> = []
    return profiles.compactMap(\.expectedAccount).filter { seen.insert($0).inserted }
  }

  func canPoll(_ account: AccountID) -> Bool { usageAccounts.contains(account) }

  private func notify() {
    objectWillChange.send()
    onChange?()
  }

  func color(_ profile: Profile) -> NSColor { Self.colors[profile.colorIndex % Self.colors.count] }

  func replaceProfiles(_ profiles: [Profile], labels: [String: String]) {
    file.profiles = profiles
    file.accountLabels = AccountNaming.cleaned(file.accountLabels.merging(labels) { _, new in new })
    migrateW2OptIn()
    save()
    check()
  }

  func update(_ profile: Profile) {
    guard let index = file.profiles.firstIndex(where: { $0.id == profile.id }),
      file.profiles[index] != profile
    else { return }
    file.profiles[index] = profile
    save()
    check()
    notify()
  }

  func remove(_ profileID: UUID) {
    file.profiles.removeAll { $0.id == profileID }
    save()
    check()
    notify()
  }

  func rePin(_ profileID: UUID, to account: AccountID) {
    guard let index = file.profiles.firstIndex(where: { $0.id == profileID }) else { return }
    file.profiles[index].expectedAccount = account
    save()
    check()
  }

  func acknowledge(_ warning: AccountWarning) {
    file.acknowledgedWarnings.append(warning.key)
    save()
    notify()
  }

  /// Warnings not yet acknowledged, in profile order.
  var openWarnings: [AccountWarning] {
    profiles.flatMap { profile -> [AccountWarning] in
      guard let status = statuses[profile.id] else { return [] }
      return [(Half.code, status.code), (Half.desktop, status.desktop)].compactMap { half, halfStatus in
        guard let halfStatus, halfStatus.isWarning else { return nil }
        let warning = AccountWarning(profileID: profile.id, half: half, status: halfStatus)
        return file.acknowledgedWarnings.contains(warning.key) ? nil : warning
      }
    }
  }

  private func check() {
    let profiles = file.profiles
    let watcher = watcher
    let work: @Sendable () -> [AccountWatcher.ProfileStatus] = { watcher.check(profiles) }
    runSource("accounts", on: watchQueue, work) { [weak self] result in
      self?.record("accounts", "ok")
      self?.apply(result)
    }
  }

  private func apply(_ result: [AccountWatcher.ProfileStatus]) {
    if let defaultProfile = profiles.first(where: { $0.code?.isDefault == true }),
      let status = result.first(where: { $0.profileID == defaultProfile.id }),
      defaultAccountHistory.last.map({ $0.1 != status.codeAccount }) ?? true
    {
      defaultAccountHistory.append((Date(), status.codeAccount))
      if defaultAccountHistory.count > 20 { defaultAccountHistory.removeFirst() }
    }
    let next = Dictionary(uniqueKeysWithValues: result.map { ($0.profileID, $0) })
    guard next != statuses else { return }
    // Desktop signed in or saved new usage figures: read them now, not at the next poll.
    let updated = result.filter {
      let old = statuses[$0.profileID]
      return $0.desktopUsageSaved != nil
        && (old?.desktopUsageSaved != $0.desktopUsageSaved || old?.desktopAccount != $0.desktopAccount)
    }.compactMap(\.desktopAccount)
    statuses = next
    for account in Set(updated).intersection(pollingAccounts) { schedule(account, after: 0) }
    notify()
  }

  private func save() {
    guard storeProblem == nil, !demo else { return }
    do {
      try store.save(file)
    } catch {
      storeProblem = "settings.json couldn't be written"
      record("settings", "write failed")
    }
  }

  // MARK: Usage

  /// Accounts whose reading is stale; kept so the item and dropdown redraw when one becomes so.
  private var staleAccounts: Set<AccountID> = []

  func isStale(_ account: AccountID, now: Date = Date()) -> Bool {
    guard let reading = usage[account]?.reading else { return false }
    return now.timeIntervalSince(reading.fetchedAt)
      > PollCadence.staleAfter(isActive: isActive(account), idleMinutes: file.idlePollMinutes)
  }

  private func checkStaleness() {
    let next = Set(pollingAccounts.filter { isStale($0) })
    guard next != staleAccounts else { return }
    staleAccounts = next
    notify()
  }

  /// Accounts that can have usage: each one expected by a profile with a Desktop half or an OAuth
  /// Code half, once.
  var usageAccounts: [AccountID] {
    var seen: Set<AccountID> = []
    return profiles.compactMap { profile in
      let kind = statuses[profile.id]?.loginKind
      let hasSource =
        profile.desktop != nil || (profile.code != nil && kind != .apiKey && kind != .cloudProvider)
      guard hasSource, let account = profile.expectedAccount, seen.insert(account).inserted
      else { return nil }
      return account
    }
  }

  var pollingAccounts: [AccountID] { usageAccounts.filter { file.usagePolling.contains($0.raw) } }

  func isPolling(_ account: AccountID) -> Bool { file.usagePolling.contains(account.raw) }

  func setPolling(_ account: AccountID, on: Bool) {
    file.usagePolling.removeAll { $0 == account.raw }
    if on { file.usagePolling.append(account.raw) }
    save()
    if on {
      schedule(account, after: 0)
    } else {
      usage[account]?.due?.cancel()
      usage[account] = nil
    }
    notify()
  }

  /// The Code half to read this account's token from: one currently signed in to it, else one
  /// that expects it.
  private func codeHalf(for account: AccountID) -> CodeHalf? {
    let withCode = profiles.filter { $0.code != nil }
    return
      (withCode.first { statuses[$0.id]?.codeAccount == account }
      ?? withCode.first { $0.expectedAccount == account })?.code
  }

  func refreshAllIfOld() { for account in pollingAccounts { refreshIfOld(account) } }

  /// The Refresh button: asks even during a rate-limit wait.
  func refreshAll() { for account in pollingAccounts { poll(account, evenIfHeld: true) } }

  func refreshIfOld(_ account: AccountID) {
    let age = usage[account]?.reading.map { Date().timeIntervalSince($0.fetchedAt) } ?? .infinity
    if age > 5 * 60 { poll(account) }
  }

  /// Desktop's own saved figures first; the Code token and the endpoint only when those are not
  /// current, since the token expires 8 h after Claude Code was last used in a terminal. During a
  /// rate-limit wait only Desktop's figures are read, unless the user clicked Refresh.
  func poll(_ account: AccountID, evenIfHeld: Bool = false) {
    guard isPolling(account), usage[account]?.inFlight != true else { return }
    guard !offline else {
      usage[account, default: UsageState()].problem = .offline
      notify()
      return
    }
    usage[account, default: UsageState()].inFlight = true
    let held = !evenIfHeld && (holds[account.raw]?.remaining(at: Date()) ?? 0) > 0
    let client = client
    let code = codeHalf(for: account)
    let mayRenew =
      file.renewLogins && usage[account]?.renewalTried.map { Date().timeIntervalSince($0) > 3600 } ?? true
    let home = NSHomeDirectory()
    let dataDirs = profiles.filter { statuses[$0.id]?.desktopAccount == account }
      .compactMap { $0.desktop?.dataDir }
    let stateFiles = profiles.compactMap { $0.code?.stateFile(home: home) }
    Task { [weak self] in
      let (saved, result, renewed) = await Task.detached(priority: .utility) {
        () async -> (UsageReading?, Result<UsageReading, SourceProblem>, Bool) in
        let saved = DesktopUsageReader.latest(account: account, dataDirs: dataDirs, stateFiles: stateFiles)
        if let saved, Date().timeIntervalSince(saved.fetchedAt) < DesktopUsageHistory.freshFor {
          return (saved, .success(saved), false)
        }
        guard !held else { return (saved, .failure(.rateLimited), false) }
        guard let code else { return (saved, .failure(.noToken), false) }
        /// The token, if it is this account's.
        func read() -> Result<OAuthCredential, SourceProblem> {
          CredentialReader.read(code.keychainItem).flatMap { credential in
            credential.problem(forAccount: account.raw).map { .failure($0) } ?? .success(credential)
          }
        }
        var credential = read()
        var renewed = false
        if mayRenew, case .success(let old) = credential, !old.isValid(at: Date()) {
          LoginRenewer.renew(code)
          renewed = true
          credential = read()
        }
        switch credential {
        case .failure(let problem): return (saved, .failure(problem), renewed)
        case .success(let credential): return (saved, await client.fetch(credential), renewed)
        }
      }.value
      if renewed { self?.usage[account]?.renewalTried = Date() }
      self?.finish(account, result, saved: saved, held: held)
    }
  }

  /// `saved` is Desktop's last sample, shown with its age when nothing newer is known. `held` means
  /// the endpoint wasn't asked, so a rate-limited result is the earlier 429, not a new one.
  private func finish(
    _ account: AccountID, _ result: Result<UsageReading, SourceProblem>, saved: UsageReading?, held: Bool
  ) {
    var state = usage[account] ?? UsageState()
    state.inFlight = false
    let known = state.reading?.fetchedAt ?? .distantPast
    switch result {
    case .success(let new):
      // The endpoint answered, as after a click on Refresh, so its wait is over.
      if new.fetchedAt != saved?.fetchedAt, holds.removeValue(forKey: account.raw) != nil {
        rateLimits.write(holds)
      }
      // Desktop's sample can be older than a figure already fetched.
      guard new.fetchedAt > known else {
        state.problem = nil
        state.backoffSteps = 0
        break
      }
      let reading = new.fillingResets(from: state.reading)
      if let fiveHour = reading.fiveHour {
        if let last = state.fiveHourSamples.last, fiveHour.percent < last.percent {
          state.fiveHourSamples = []
        }
        state.fiveHourSamples.append(Pace.Sample(at: reading.fetchedAt, percent: fiveHour.percent))
        state.fiveHourSamples.removeAll { reading.fetchedAt.timeIntervalSince($0.at) > 3600 }
      }
      state.reading = reading
      state.problem = nil
      state.backoffSteps = 0
    case .failure(let problem):
      state.problem = problem
      if let saved, saved.fetchedAt > known { state.reading = saved.fillingResets(from: state.reading) }
      if held {
        state.backoffSteps = holds[account.raw]?.steps ?? state.backoffSteps
      } else if problem == .rateLimited || problem == .transient || problem == .timedOut {
        state.backoffSteps += 1
      }
    }
    usage[account] = state
    record("usage " + label(account), state.problem?.label ?? "ok")
    notify()
    var wait = interval(account)
    if case .failure(.rateLimited) = result {
      if held {
        wait = holds[account.raw]?.remaining(at: Date()) ?? 0
      } else {
        holds[account.raw] = RateLimitHold(until: Date() + wait, steps: state.backoffSteps)
        rateLimits.write(holds)
      }
    }
    schedule(account, after: wait)
  }

  private func interval(_ account: AccountID) -> TimeInterval {
    PollCadence.interval(
      isActive: isActive(account), idleMinutes: file.idlePollMinutes,
      backoffSteps: usage[account]?.backoffSteps ?? 0)
  }

  /// Brings the next fetch forward when the account became active, or after a settings change.
  private func reschedule(_ account: AccountID) {
    guard let state = usage[account], !state.inFlight, let fetched = state.reading?.fetchedAt else { return }
    let wait = max(0, fetched.addingTimeInterval(interval(account)).timeIntervalSinceNow)
    schedule(account, after: wait)
  }

  /// Monotonic: DispatchTime runs on the uptime clock, so a wall-clock change can't fire a poll
  /// early; after sleep, the wake handler reschedules with jitter (brief §5, Usage).
  private func schedule(_ account: AccountID, after delay: TimeInterval) {
    usage[account]?.due?.cancel()
    guard isPolling(account) else { return }
    let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.poll(account) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, 1), execute: item)
    usage[account, default: UsageState()].due = item
  }

  /// W2 kept the default profile's opt-in in UserDefaults; it moves to the settings file here.
  private func migrateW2OptIn() {
    let key = "usagePolling.defaultProfile"
    guard UserDefaults.standard.bool(forKey: key),
      let account = profiles.first(where: { $0.code?.isDefault == true })?.expectedAccount
    else { return }
    if !isPolling(account) { file.usagePolling.append(account.raw) }
    save()
    UserDefaults.standard.removeObject(forKey: key)
  }
}

#if DEBUG
  extension AppModel {
    /// Made-up profiles, accounts and usage for screenshots: launch with `-crabmonDemo YES`, and
    /// `-crabmonDemoFolder <path>` to watch a folder of sample checkouts. Nothing is read from the
    /// user's Claude folders or Keychain, nothing is fetched, and settings are never saved.
    func startDemo(folder: String?) {
      demo = true
      let home = NSHomeDirectory()
      let personal = AccountID("demo-personal")
      let work = AccountID("demo-work")
      let profiles = [
        Profile(
          name: "Personal", colorIndex: 0,
          code: CodeHalf(isDefault: true, path: home + "/.claude", configDirStrings: []),
          desktop: DesktopHalf(isDefault: true, dataDir: home + "/Library/Application Support/Claude"),
          expectedAccount: personal,
          hotkey: Hotkey(keyCode: 18, modifiers: Hotkey.control | Hotkey.option, key: "1")),
        Profile(
          name: "Work", colorIndex: 1,
          code: CodeHalf(
            isDefault: false, path: home + "/.claude-work", configDirStrings: ["~/.claude-work"]),
          desktop: DesktopHalf(isDefault: false, dataDir: home + "/Library/Application Support/Claude-work"),
          expectedAccount: work,
          hotkey: Hotkey(keyCode: 19, modifiers: Hotkey.control | Hotkey.option, key: "2")),
      ]
      file = SettingsFile(
        profiles: profiles, accountLabels: [personal.raw: "Personal", work.raw: "Work"],
        usagePolling: [personal.raw, work.raw],
        watchedFolders: folder.map { [WatchedFolder(path: $0, depth: 1)] } ?? [])
      file.terminalApp = nil
      for profile in profiles {
        statuses[profile.id] = AccountWatcher.ProfileStatus(
          profileID: profile.id, code: .matches, desktop: .matches, codeAccount: profile.expectedAccount,
          desktopAccount: profile.expectedAccount, loginKind: .oauth)
      }
      let now = Date()
      func reading(_ fiveHour: Double, _ week: Double, fiveHourIn: Double, weekIn: Double) -> UsageReading? {
        let iso = ISO8601DateFormatter()
        let json = """
          {"five_hour": {"utilization": \(fiveHour), "resets_at": "\(iso.string(from: now + fiveHourIn))"},
           "seven_day": {"utilization": \(week), "resets_at": "\(iso.string(from: now + weekIn))"}}
          """
        return try? UsageReading.decode(Data(json.utf8), fetchedAt: now - 40).get()
      }
      usage[personal] = UsageState(reading: reading(46, 63, fiveHourIn: 2.4 * 3600, weekIn: 3.2 * 86400))
      usage[work] = UsageState(reading: reading(12, 28, fiveHourIn: 4.1 * 3600, weekIn: 0.7 * 86400))
      notify()
    }
  }
#endif
