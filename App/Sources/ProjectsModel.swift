import AppKit
import Combine
import CrabMonCore
import CrabMonSystem

/// Watched checkouts (brief §5, Watched checkouts): found by scanning the watched folders, lists
/// refreshed on ref events, status only while the popover is open.
@MainActor
final class ProjectsModel: ObservableObject {
  enum StatusState: Equatable {
    case loading
    case known(GitStatus)
    case unknown(GitProblem)
  }

  struct Lists: Equatable {
    var worktrees: [GitWorktree] = []
    var branches: [GitBranch] = []
    /// Commit times of detached worktree heads.
    var detachedTimes: [String: Date] = [:]
    var problem: GitProblem?
    var loadedAt: Date?
  }

  private let settings: AppModel
  private let queue = DispatchQueue(label: "crab-mon.git-find", qos: .utility)
  /// Lists refresh 2 at a time and status 4 at a time, so many checkouts never park many threads;
  /// the reader caps git processes at 4 overall.
  private let listQueue = ProjectsModel.operationQueue("crab-mon.git-lists", width: 2)
  private let statusQueue = ProjectsModel.operationQueue("crab-mon.git-status", width: 4)

  private static func operationQueue(_ name: String, width: Int) -> OperationQueue {
    let queue = OperationQueue()
    queue.name = name
    queue.maxConcurrentOperationCount = width
    queue.qualityOfService = .utility
    return queue
  }
  private var reader: GitReader?
  private var watcher: RefWatcher?
  private var throttle = RefreshThrottle()
  private var pendingRefresh: Set<String> = []
  private var statusToken: ProcessRunner.CancelToken?
  private var foundFor: [WatchedFolder] = []
  private var gitPathFor: String??

  @Published private(set) var gitProblem: GitProblem?
  @Published private(set) var gitVersion: String?
  var gitPath: String? { reader?.git }
  @Published private(set) var checkouts: [Checkout] = []
  @Published private(set) var folderProblems: [String: GitProblem] = [:]
  @Published private(set) var lists: [String: Lists] = [:]
  @Published private(set) var statuses: [String: StatusState] = [:]
  @Published private(set) var scanning = false
  @Published var expanded: Set<String> = []
  /// Processes in watched worktrees, from the 60 s pass.
  @Published private(set) var work = WorkProcesses()
  /// Listening ports, read when the Ports tab opens or refreshes.
  @Published private(set) var portGroups: [PortGroup] = []
  @Published private(set) var portsAt: Date?
  @Published private(set) var portsLoading = false
  private var processTick: Timer?
  var onChange: (() -> Void)?

  init(settings: AppModel) { self.settings = settings }

  // MARK: Processes and ports

  /// Every live worktree path of every checkout, for tying processes to worktrees.
  private var worktreePaths: [String] {
    checkouts.flatMap { checkout in
      [checkout.path] + (lists[checkout.id]?.worktrees ?? []).filter { !$0.prunable && !$0.bare }.map(\.path)
    }
  }

  /// The 60 s process pass runs only while checkouts are watched.
  private func updateProcessTick() {
    if checkouts.isEmpty {
      processTick?.invalidate()
      processTick = nil
      if work != WorkProcesses() { work = WorkProcesses() }
      return
    }
    guard processTick == nil else { return }
    let tick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.scanProcesses() }
    }
    tick.tolerance = 10
    RunLoop.main.add(tick, forMode: .common)
    processTick = tick
  }

  /// Coalesces the first-load scans of many checkouts into one pass.
  private var processScanPending = false
  private func scheduleProcessScan() {
    guard !processScanPending else { return }
    processScanPending = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
      MainActor.assumeIsolated {
        self?.processScanPending = false
        self?.scanProcesses()
      }
    }
  }

  private func scanProcesses() {
    let paths = worktreePaths
    queue.async {
      let result = WorkScanner.scan(worktrees: paths, ports: false)
      Task { @MainActor [weak self] in
        guard let self, result != self.work else { return }
        self.work = result
        self.notify()
      }
    }
  }

  func refreshPorts() {
    let paths = worktreePaths
    portsLoading = true
    queue.async {
      let result = WorkScanner.scan(worktrees: paths, ports: true)
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.portsLoading = false
        self.portGroups = PortGroup.build(result)
        self.portsAt = Date()
        if !paths.isEmpty, result.processes.filter({ $0.worktree != nil }) != self.work.processes {
          self.work = WorkProcesses(processes: result.processes.filter { $0.worktree != nil })
          self.notify()
        }
      }
    }
  }

  /// "checkout" for a main worktree, "checkout · branch" for a linked one.
  func label(worktree: String) -> String {
    for checkout in checkouts {
      if worktree == checkout.path { return checkout.name }
      if let linked = lists[checkout.id]?.worktrees.first(where: { $0.path == worktree }) {
        return checkout.name + " · " + (linked.branch ?? URL(fileURLWithPath: worktree).lastPathComponent)
      }
    }
    return URL(fileURLWithPath: worktree).lastPathComponent
  }

  func processSummary(_ checkout: Checkout) -> String {
    let paths = Set([checkout.path] + (lists[checkout.id]?.worktrees.map(\.path) ?? []))
    let counts = work.counts(in: paths)
    return ProcessKind.allCases.compactMap { kind in
      counts[kind].map { "\($0) \(kind.rawValue)" }
    }.joined(separator: " · ")
  }

  // MARK: Finding

  /// Re-finds checkouts when the watched folders or the git path changed.
  func settingsChanged() {
    let folders = settings.file.watchedFolders
    let gitPath = settings.file.gitPath
    guard folders != foundFor || gitPathFor != .some(gitPath) else { return }
    foundFor = folders
    gitPathFor = .some(gitPath)
    findCheckouts()
  }

  func findCheckouts() {
    let folders = settings.file.watchedFolders
    let configured = settings.file.gitPath
    scanning = true
    queue.async {
      let reader = GitReader.locate(configured: configured)
      let found = reader.map { CheckoutFinder.find(folders, reader: $0) }
      Task { @MainActor [weak self] in self?.found(reader, found) }
    }
  }

  private func found(_ reader: GitReader?, _ found: CheckoutFinder.Found?) {
    scanning = false
    self.reader = reader
    gitVersion = reader?.version
    guard let reader, let found else {
      gitProblem = settings.file.watchedFolders.isEmpty ? nil : .notInstalled
      checkouts = []
      lists = [:]
      watcher?.stop()
      updateProcessTick()
      notify()
      return
    }
    gitProblem = nil
    checkouts = found.checkouts
    folderProblems = found.problems
    let keep = Set(checkouts.map(\.id))
    lists = lists.filter { keep.contains($0.key) }
    for checkout in checkouts { loadLists(checkout) }
    let watcher =
      watcher ?? RefWatcher { [weak self] paths in Task { @MainActor in self?.refChanged(paths) } }
    self.watcher = watcher
    watcher.watch(checkouts.map(\.commonDir))
    updateProcessTick()
    notify()
  }

  private func refChanged(_ paths: [String]) {
    for checkout in checkouts where paths.contains(where: checkout.isRefPath) {
      scheduleLists(checkout)
    }
  }

  /// At most one list refresh per checkout per 30 s; later events fold into the scheduled one.
  private func scheduleLists(_ checkout: Checkout) {
    guard !pendingRefresh.contains(checkout.id) else { return }
    let wait = throttle.due(checkout.id, now: Date()).timeIntervalSinceNow
    pendingRefresh.insert(checkout.id)
    DispatchQueue.main.asyncAfter(deadline: .now() + max(wait, 0)) { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.pendingRefresh.remove(checkout.id)
        if let current = self.checkouts.first(where: { $0.id == checkout.id }) { self.loadLists(current) }
      }
    }
  }

  private func loadLists(_ checkout: Checkout) {
    guard let reader else { return }
    throttle.ran(checkout.id, at: Date())
    listQueue.addOperation {
      var result = Lists()
      switch reader.worktrees(checkout.path) {
      case .success(let worktrees): result.worktrees = worktrees
      case .failure(let problem): result.problem = problem
      }
      switch reader.branches(checkout.path) {
      case .success(let branches): result.branches = branches
      case .failure(let problem): result.problem = result.problem ?? problem
      }
      let detached = result.worktrees.filter { $0.detached && !$0.prunable }.compactMap(\.head)
      result.detachedTimes = reader.commitTimes(checkout.path, detached)
      result.loadedAt = Date()
      Task { @MainActor [weak self] in
        guard let self, self.checkouts.contains(where: { $0.id == checkout.id }) else { return }
        if self.lists[checkout.id] != result {
          let first = self.lists[checkout.id] == nil
          self.lists[checkout.id] = result
          // The first lists bring the worktree paths the process pass needs.
          if first { self.scheduleProcessScan() }
          self.notify()
        }
      }
    }
  }

  // MARK: Status

  /// On popover open: status for each checkout's main worktree, each worktree with a live
  /// session, and each expanded checkout's worktrees; at most 4 git processes at once.
  func popoverOpened() {
    statusToken?.cancel()
    let token = ProcessRunner.CancelToken()
    statusToken = token
    let sessionCwds = settings.sessions.sessions.compactMap(\.cwd)
    var targets: [String] = []
    for checkout in checkouts where !checkout.bare {
      targets.append(checkout.path)
      let worktrees = (lists[checkout.id]?.worktrees ?? []).filter { !$0.prunable && !$0.bare }.map(\.path)
      let withSession = Set(sessionCwds.compactMap { WorktreeSessions.owner(of: $0, among: worktrees) })
      for path in worktrees
      where path != checkout.path && (withSession.contains(path) || expanded.contains(checkout.id)) {
        targets.append(path)
      }
    }
    refreshStatus(targets, token: token)
  }

  func popoverClosed() {
    statusToken?.cancel()
    statusQueue.cancelAllOperations()
    statusToken = nil
    for (path, state) in statuses where state == .loading { statuses[path] = nil }
  }

  func toggle(_ checkout: Checkout) {
    if expanded.remove(checkout.id) == nil {
      expanded.insert(checkout.id)
      let paths = (lists[checkout.id]?.worktrees ?? []).filter {
        !$0.prunable && !$0.bare && $0.path != checkout.path
      }
      .map(\.path).filter { statuses[$0] == nil }
      if let token = statusToken { refreshStatus(paths, token: token) }
    }
  }

  private func refreshStatus(_ paths: [String], token: ProcessRunner.CancelToken) {
    guard let reader else { return }
    for path in paths {
      if statuses[path] == nil { statuses[path] = .loading }
      statusQueue.addOperation {
        let result = reader.status(path, cancel: token)
        Task { @MainActor [weak self] in
          guard let self, !token.isCancelled else { return }
          switch result {
          case .success(let status): self.statuses[path] = .known(status)
          case .failure(let problem): self.statuses[path] = .unknown(problem)
          }
        }
      }
    }
  }

  // MARK: Summary

  func lastChange(_ worktree: GitWorktree, in checkout: Checkout) -> Date? {
    let list = lists[checkout.id]
    if let branch = worktree.branch { return list?.branches.first { $0.name == branch }?.committed }
    return worktree.head.flatMap { list?.detachedTimes[$0] }
  }

  /// The newest commit on any branch, or on a detached worktree head.
  func lastChange(_ checkout: Checkout) -> Date? {
    let list = lists[checkout.id]
    return ((list?.branches.map(\.committed) ?? []) + (list?.detachedTimes.values.map { $0 } ?? [])).max()
  }

  /// Active checkouts first, newest change first; then the rest by name.
  var orderedCheckouts: (active: [Checkout], inactive: [Checkout]) {
    let now = Date()
    let active = checkouts.filter {
      Activity.isActive(lastChange($0), now: now, days: settings.file.activeDays) || hasSession($0)
    }
    let inactive = checkouts.filter { checkout in !active.contains { $0.id == checkout.id } }
    return (
      active.sorted { (lastChange($0) ?? .distantPast) > (lastChange($1) ?? .distantPast) },
      inactive.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    )
  }

  func hasSession(_ checkout: Checkout) -> Bool {
    let paths = [checkout.path] + (lists[checkout.id]?.worktrees.map(\.path) ?? [])
    return settings.sessions.sessions.contains { session in
      session.cwd.map { cwd in paths.contains { cwd == $0 || cwd.hasPrefix($0 + "/") } } ?? false
    }
  }

  func activeWorktrees(_ checkout: Checkout, now: Date = Date()) -> [GitWorktree] {
    (lists[checkout.id]?.worktrees ?? []).filter {
      !$0.prunable && !$0.bare
        && Activity.isActive(lastChange($0, in: checkout), now: now, days: settings.file.activeDays)
    }
  }

  func activeBranches(_ checkout: Checkout, now: Date = Date()) -> [GitBranch] {
    (lists[checkout.id]?.branches ?? []).filter {
      Activity.isActive($0.committed, now: now, days: settings.file.activeDays)
    }
  }

  var totals: (worktrees: Int, branches: Int, processes: Int) {
    let now = Date()
    let lists = checkouts.reduce((0, 0)) { sum, checkout in
      (sum.0 + activeWorktrees(checkout, now: now).count, sum.1 + activeBranches(checkout, now: now).count)
    }
    return (lists.0, lists.1, work.inWorktrees)
  }

  func sessionCount(_ worktree: String, among worktrees: [String]) -> Int {
    settings.sessions.sessions.compactMap(\.cwd).filter {
      WorktreeSessions.owner(of: $0, among: worktrees) == worktree
    }.count
  }

  // MARK: Folders

  /// Opens a folder picker; the folder is listed once at once, so a privacy prompt for a
  /// protected folder appears now, in context (brief §5, Watched checkouts).
  func addFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = true
    panel.prompt = "Watch"
    panel.message = "Choose folders that hold your git checkouts."
    NSApp.activate()
    guard panel.runModal() == .OK else { return }
    var folders = settings.file.watchedFolders
    for url in panel.urls {
      _ = try? FileManager.default.contentsOfDirectory(atPath: url.path)
      let path = url.standardizedFileURL.path
      if !folders.contains(where: { $0.path == path }) {
        // A folder that is itself a checkout needs depth 0; a folder of checkouts, depth 1.
        let depth = CheckoutFinder.kind(path) == .folder ? 1 : 0
        folders.append(WatchedFolder(path: path, depth: depth))
      }
    }
    settings.setWatchedFolders(folders)
  }

  func setDepth(_ folder: WatchedFolder, _ depth: Int) {
    var folders = settings.file.watchedFolders
    guard let index = folders.firstIndex(of: folder) else { return }
    folders[index].depth = min(max(depth, 0), WatchedFolder.maxDepth)
    settings.setWatchedFolders(folders)
  }

  func remove(_ folder: WatchedFolder) {
    settings.setWatchedFolders(settings.file.watchedFolders.filter { $0 != folder })
  }

  private func notify() {
    objectWillChange.send()
    onChange?()
  }
}
