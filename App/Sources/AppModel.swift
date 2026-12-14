import AppKit
import Combine
import CrabMonCore
import CrabMonSystem

/// The app's state: profiles, their account status, and usage per opted-in account.
/// Everything the status items show comes from here.
@MainActor
final class AppModel: ObservableObject {
  static let colors: [NSColor] = [
    .systemBlue, .systemOrange, .systemGreen, .systemPink, .systemPurple, .systemTeal,
  ]

  struct UsageState {
    var reading: UsageReading?
    var problem: SourceProblem?
    var interval: TimeInterval = 5 * 60
    /// 5-hour readings of the last hour, for the pace fit; cleared when the window resets.
    var fiveHourSamples: [Pace.Sample] = []
    var timer: Timer?
    var inFlight = false
  }

  private let store = ProfileStore()
  private let watcher = AccountWatcher()
  private let watchQueue = DispatchQueue(label: "crab-mon.account-watch", qos: .utility)
  private let client = UsageClient()
  private var tick: Timer?

  private(set) var file = ProfileFile()
  /// Set when profiles.json exists but cannot be used; crab-mon then writes nothing to it.
  private(set) var storeProblem: String?
  private(set) var statuses: [UUID: AccountWatcher.ProfileStatus] = [:]
  private(set) var usage: [AccountID: UsageState] = [:]
  var onChange: (() -> Void)?
  var onFirstRun: (() -> Void)?

  func start() {
    switch store.load() {
    case .firstRun: onFirstRun?()
    case .loaded(let file):
      self.file = file
      migrateW2OptIn()
    case .unusable(let reason): storeProblem = reason
    }
    let tick = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.check() }
    }
    tick.tolerance = 1
    RunLoop.main.add(tick, forMode: .common)
    self.tick = tick
    check()
    for account in pollingAccounts { schedule(account, after: 0) }
  }

  // MARK: Profiles

  var profiles: [Profile] { file.profiles }

  /// The account's name; two accounts sharing a name are told apart by their ID's last digits.
  func label(_ id: AccountID) -> String {
    let base = file.label(for: id)
    let shared = file.accountLabels.contains { $0.key != id.raw && $0.value == base }
    return shared ? "\(base) (…\(id.raw.suffix(4)))" : base
  }

  func rename(_ id: AccountID, to label: String) {
    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    file.accountLabels[id.raw] = trimmed
    save()
    notify()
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
    file.accountLabels.merge(labels) { _, new in new }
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
    watchQueue.async {
      let result = watcher.check(profiles)
      Task { @MainActor [weak self] in self?.apply(result) }
    }
  }

  private func apply(_ result: [AccountWatcher.ProfileStatus]) {
    let next = Dictionary(uniqueKeysWithValues: result.map { ($0.profileID, $0) })
    guard next != statuses else { return }
    statuses = next
    notify()
  }

  private func save() {
    guard storeProblem == nil else { return }
    do { try store.save(file) } catch { storeProblem = "profiles.json could not be written" }
  }

  // MARK: Usage

  /// Accounts that can have usage: each OAuth Code half's expected account, once.
  var usageAccounts: [AccountID] {
    var seen: Set<AccountID> = []
    return profiles.compactMap { profile in
      guard profile.code != nil, let account = profile.expectedAccount,
        statuses[profile.id]?.loginKind != .apiKey, statuses[profile.id]?.loginKind != .cloudProvider,
        seen.insert(account).inserted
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
      usage[account]?.timer?.invalidate()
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

  func refreshAll() { for account in pollingAccounts { poll(account) } }

  func refreshIfOld(_ account: AccountID) {
    let age = usage[account]?.reading.map { Date().timeIntervalSince($0.fetchedAt) } ?? .infinity
    if age > 5 * 60 { poll(account) }
  }

  func poll(_ account: AccountID) {
    guard isPolling(account), usage[account]?.inFlight != true else { return }
    guard let code = codeHalf(for: account) else {
      finish(account, .failure(.noToken))
      return
    }
    usage[account, default: UsageState()].inFlight = true
    let client = client
    let item = code.keychainItem
    Task { [weak self] in
      let result = await Task.detached(priority: .utility) {
        () async -> Result<UsageReading, SourceProblem> in
        switch CredentialReader.read(item) {
        case .failure(let problem): return .failure(problem)
        case .success(let credential):
          if let id = credential.accountID, id != account.raw { return .failure(.noToken) }
          return await client.fetch(credential)
        }
      }.value
      self?.finish(account, result)
    }
  }

  private func finish(_ account: AccountID, _ result: Result<UsageReading, SourceProblem>) {
    var state = usage[account] ?? UsageState()
    state.inFlight = false
    switch result {
    case .success(let reading):
      if let fiveHour = reading.fiveHour {
        if let last = state.fiveHourSamples.last, fiveHour.percent < last.percent {
          state.fiveHourSamples = []
        }
        state.fiveHourSamples.append(Pace.Sample(at: reading.fetchedAt, percent: fiveHour.percent))
        state.fiveHourSamples.removeAll { reading.fetchedAt.timeIntervalSince($0.at) > 3600 }
      }
      state.reading = reading
      state.problem = nil
      state.interval = 5 * 60
    case .failure(let problem):
      state.problem = problem
      if problem == .rateLimited || problem == .transient {
        state.interval = min(state.interval * 2, 60 * 60)
      }
    }
    usage[account] = state
    notify()
    schedule(account, after: state.interval)
  }

  private func schedule(_ account: AccountID, after delay: TimeInterval) {
    usage[account]?.timer?.invalidate()
    guard isPolling(account) else { return }
    let timer = Timer(timeInterval: max(delay, 1), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll(account) }
    }
    timer.tolerance = 10
    RunLoop.main.add(timer, forMode: .common)
    usage[account, default: UsageState()].timer = timer
  }

  /// W2 kept the default profile's opt-in in UserDefaults; it moves to profiles.json here.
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
