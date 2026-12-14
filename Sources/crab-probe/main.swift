// crab-probe: answers the brief's first-build-task questions (brief §4) on the machine it runs on.
// It prints only yes/no answers, names, dates, sizes and short hashes. It never prints a token,
// an email, an environment value or a raw account ID, and $HOME is shown as "~".
import CrabMonCore
import CrabMonSystem
import CryptoKit
import Foundation

nonisolated(unsafe) let home = NSHomeDirectory()
nonisolated(unsafe) let fm = FileManager.default
nonisolated(unsafe) let now = Date()
func tilde(_ path: String) -> String { path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path }
func shortHash(_ s: String) -> String {
  SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(6).description
}
func age(_ date: Date?) -> String {
  guard let date else { return "?" }
  let h = now.timeIntervalSince(date) / 3600
  return abs(h) < 48 ? String(format: "%.1f h", h) : String(format: "%.0f d", h / 24)
}
func jsonObject(_ path: String) -> [String: Any]? {
  guard let data = fm.contents(atPath: path) else { return nil }
  return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
}
func accountHash(_ path: String) -> String {
  guard let obj = jsonObject(path) else { return "unreadable" }
  guard let account = obj["oauthAccount"] as? [String: Any], let id = account["accountUuid"] as? String else {
    return "no oauthAccount"
  }
  return shortHash(id)
}
func mtime(_ path: String) -> Date? { (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date }

if !CommandLine.arguments.contains("--rusage") {
  print("crab-probe \(CrabMonCore.version) — \(ISO8601DateFormatter().string(from: now))")
  print("macOS \(Foundation.ProcessInfo.processInfo.operatingSystemVersionString)\n")
}

// N. Resource sample (W8): `crab-probe --rusage <pid>` prints one CSV line for the budget trace:
// unix time, CPU seconds, package idle wakeups, interrupt wakeups, physical footprint in bytes,
// live child processes.
if let flag = CommandLine.arguments.firstIndex(of: "--rusage"),
  flag + 1 < CommandLine.arguments.count, let pid = Int32(CommandLine.arguments[flag + 1])
{
  var info = rusage_info_v4()
  let status = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
  }
  guard status == 0 else {
    FileHandle.standardError.write(Data("no such process\n".utf8))
    exit(1)
  }
  var timebase = mach_timebase_info_data_t()
  mach_timebase_info(&timebase)
  let ticks = Double(info.ri_user_time + info.ri_system_time)
  let cpuSeconds = ticks * Double(timebase.numer) / Double(timebase.denom) / 1e9
  let children = ProcessTable.currentUser(details: false).filter { $0.parentPID == pid }.count
  print(
    "\(Int(Date().timeIntervalSince1970)),\(String(format: "%.3f", cpuSeconds)),\(info.ri_pkg_idle_wkups),"
      + "\(info.ri_interrupt_wkups),\(info.ri_phys_footprint),\(children)")
  exit(0)
}

// M. Contract mode (W8): `crab-probe --contract-pid <pid> --expect "<rule label>"`. The nightly job
// starts the latest Claude Code, native or npm, and checks that crab-mon still recognizes its process:
// the first matching install-layout rule and the process kind. Exits 1 on a mismatch.
if let flag = CommandLine.arguments.firstIndex(of: "--contract-pid"),
  flag + 1 < CommandLine.arguments.count, let pid = Int32(CommandLine.arguments[flag + 1])
{
  let expected = CommandLine.arguments.firstIndex(of: "--expect").flatMap {
    $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil
  }
  print("## M. Contract for pid \(pid)")
  guard let running = ProcessTable.currentUser().first(where: { $0.pid == pid }) else {
    print("  FAIL: no such process of the current user")
    exit(1)
  }
  let argv = running.args?.argv ?? []
  let entry = ProcessEntry(
    pid: pid, parentPID: running.parentPID, startTime: running.startTime,
    executablePath: running.executablePath, argv: argv)
  let rule = UnmappedRule.builtIn.first { $0.matches(entry) }?.label
  let kind = ProcessKind.classify(executable: running.executablePath, argv: argv)
  print("  executable: \(tilde(running.executablePath ?? "?"))")
  print("  argv[0..1]: \(argv.prefix(2).map { tilde($0) })")
  print("  rule: \(rule ?? "none"), kind: \(kind.rawValue)")
  var failed = false
  if let expected, rule != expected {
    print("  FAIL: expected rule \(expected)")
    failed = true
  }
  if kind != .claude {
    print("  FAIL: expected kind claude")
    failed = true
  }
  print(failed ? "  contract broken" : "  contract holds")
  exit(failed ? 1 : 0)
}

// A. Keychain items (names and dates only)
print("## A. Keychain items")
let items = KeychainCatalog.claudeItems()
for item in items { print("- \(item.service)  kind=\(item.kind)  modified \(age(item.modified)) ago") }

// B. Code config dirs: candidates, sign-in evidence, spellings matched to items
print("\n## B. Claude Code config dirs")
let itemNames = Set(items.map(\.service))
let candidates = ((try? fm.contentsOfDirectory(atPath: home)) ?? []).filter { $0.hasPrefix(".claude") }
  .sorted()
for name in candidates {
  let path = home + "/" + name
  var isDir: ObjCBool = false
  guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
  let state = path + "/.claude.json"
  let hasState = fm.fileExists(atPath: state)
  let spellings = [path, path + "/", "~/" + name, (path as NSString).resolvingSymlinksInPath]
  let matched = Set(spellings).filter { itemNames.contains(KeychainItemName.forConfigDir($0).service) }
  print(
    "- \(tilde(path))  state=\(hasState ? accountHash(state) : "none")  items matched by spelling: "
      + (matched.isEmpty
        ? "none"
        : matched.map { "\(tilde($0)) -> \(KeychainItemName.forConfigDir($0).service)" }.joined(
          separator: ", ")))
}
print("- default state ~/.claude.json  account=\(accountHash(home + "/.claude.json"))")

// C. Silent `security` read per credential item
print("\n## C. Silent read through /usr/bin/security (5 s timeout)")
for item in items {
  switch item.kind {
  case .defaultProfile, .configDir, .overflow: break
  default: continue
  }
  let result = ProcessRunner.run(
    "/usr/bin/security", ["find-generic-password", "-s", item.service, "-w"], timeout: 5)
  let shape = CredentialShape.inspect(result.stdout)
  let expiry =
    shape?.expiresAt.map {
      $0 > now
        ? "expires in \(age(now.addingTimeInterval(now.timeIntervalSince($0))))" : "expired \(age($0)) ago"
    } ?? "no expiresAt"
  print(
    "- \(item.service): outcome=\(result.outcome) \(Int(result.elapsed * 1000)) ms, bytes=\(shape?.byteCount ?? 0), json=\(shape?.isJSON ?? false), \(expiry)"
  )
  // Only Claude's own keys: other entries (MCP logins) are named after the user's servers.
  let claudeKeys = shape?.keyPaths.filter { $0.hasPrefix("claudeAiOauth") } ?? []
  let otherTopLevel = shape?.keyPaths.filter { !$0.contains(".") && $0 != "claudeAiOauth" } ?? []
  if !claudeKeys.isEmpty {
    print("    keys: \(claudeKeys.joined(separator: ", "))  other top-level: \(otherTopLevel)")
  }
  if let expires = shape?.expiresAt, let modified = item.modified {
    print(
      String(format: "    expiresAt − item modified = %.2f h", expires.timeIntervalSince(modified) / 3600))
  }
}

// D. Default state file and siblings: account history
print("\n## D. Default state file and siblings")
let siblings = ((try? fm.contentsOfDirectory(atPath: home)) ?? []).filter { $0.hasPrefix(".claude.json") }
  .sorted()
for name in siblings {
  print(
    "- ~/\(name)  account=\(accountHash(home + "/" + name))  modified \(age(mtime(home + "/" + name))) ago")
}

// E. Desktop data dirs
print("\n## E. Desktop data dirs")
let support = home + "/Library/Application Support"
for name in ((try? fm.contentsOfDirectory(atPath: support)) ?? []).filter({ $0.hasPrefix("Claude") }).sorted()
{
  let dir = support + "/" + name
  let config = jsonObject(dir + "/config.json")
  let account = (config?["lastKnownAccountUuid"] as? String).map(shortHash) ?? "none"
  let themeKeys =
    config.map { $0.keys.filter { $0.lowercased().contains("theme") || $0 == "darkMode" }.sorted() } ?? []
  let history = jsonObject(dir + "/plan-usage-history.json")
  let samples = (history?["samples"] as? [Any])?.count
  print(
    "- \(name): config.json=\(config != nil) account=\(account) themeKeys=\(themeKeys) usageHistorySamples=\(samples.map(String.init) ?? "none")"
  )
}

// F. Claude processes
print("\n## F. Claude processes (current user)")
let procs = ProcessTable.currentUser()
nonisolated(unsafe) let byPID = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
func pattern(_ p: String) -> String {
  tilde(p).replacingOccurrences(of: #"/\d+\.\d+\.\d+[^/]*"#, with: "/<ver>", options: .regularExpression)
}
nonisolated(unsafe) let desktopMains = procs.filter {
  $0.executablePath?.hasSuffix(".app/Contents/MacOS/Claude") == true
}
for main in desktopMains {
  let dir = main.args?.flagValue("--user-data-dir").map(tilde) ?? "(no flag: default)"
  print("- Desktop main pid=\(main.pid) data dir=\(dir)")
}
func desktopAncestor(_ p: RunningProcess) -> RunningProcess? {
  var current = byPID[p.parentPID]
  var hops = 0
  while let c = current, hops < 20 {
    if desktopMains.contains(where: { $0.pid == c.pid }) { return c }
    current = byPID[c.parentPID]
    hops += 1
  }
  return nil
}
var groups: [String: Int] = [:]
for p in procs {
  guard let exe = p.executablePath else { continue }
  let argv0 = p.args?.argv.first.map { ($0 as NSString).lastPathComponent } ?? "?"
  let argv1 = p.args?.argv.dropFirst().first ?? ""
  let isClaudeCLI =
    exe.contains("/claude/versions/") || exe.contains("/claude-code") || argv0 == "claude"
    || argv1.contains("claude-code")
  guard isClaudeCLI, !exe.contains("Claude.app/Contents/Frameworks") else { continue }
  let ancestor = desktopAncestor(p).map { "desktop pid \($0.pid)" } ?? "no desktop ancestor"
  groups["kernel name=\(p.name) exe=\(pattern(exe)) argv0=\(argv0) | \(ancestor)", default: 0] += 1
}
for (key, count) in groups.sorted(by: { $0.key < $1.key }) { print("- \(count)× \(key)") }

// G. Session files
print("\n## G. Session files per config dir")
for name in candidates {
  let dir = home + "/" + name + "/sessions"
  guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
  var alive = 0
  var kinds: [String: Int] = [:]
  for file in files where file.hasSuffix(".json") {
    guard let obj = jsonObject(dir + "/" + file), let pid = obj["pid"] as? Int else { continue }
    if kill(pid_t(pid), 0) == 0 { alive += 1 }
    kinds["kind=\(obj["kind"] ?? "?") entrypoint=\(obj["entrypoint"] ?? "?")", default: 0] += 1
  }
  print(
    "- ~/\(name)/sessions: \(files.count) files, \(alive) alive; \(kinds.sorted { $0.key < $1.key }.map { "\($0.value)× \($0.key)" }.joined(separator: "; "))"
  )
}

// H. Discovery on this machine (W3): proposals, with account IDs shown as short hashes only.
print("\n## H. Discovery proposals")
do {
  func short(_ id: AccountID) -> String { shortHash(id.raw) }
  let result = Discovery.propose(MachineScanner().snapshot())
  for proposal in result.proposals {
    let code = proposal.code.map { $0.isDefault ? "default" : ($0.path as NSString).lastPathComponent } ?? "–"
    let desktop = proposal.desktop.map { ($0.dataDir as NSString).lastPathComponent } ?? "–"
    let expected: String
    switch proposal.expected {
    case .agreed(let id): expected = "agreed " + short(id)
    case .choose(let ids): expected = "choose " + ids.map(short).joined(separator: "/")
    case .none: expected = "none"
    }
    print(
      "  \(proposal.name): code=\(code) desktop=\(desktop) expected=\(expected)"
        + (proposal.pairingCandidates.isEmpty ? "" : " candidates=\(proposal.pairingCandidates.count)"))
  }
  print("  not signed in: \(result.notSignedIn.map { ($0 as NSString).lastPathComponent })")
  print("  orphan items: \(result.orphanItems.count)")
}

// I. Desktop instances matched to saved profiles (W4).
print("\n## I. Desktop instances and profiles")
do {
  let running = ProcessTable.currentUser()
    .filter { $0.executablePath?.hasSuffix("/Contents/MacOS/Claude") == true }
    .map { DesktopInstances.Running(pid: $0.pid, args: $0.args) }
  let profiles: [Profile]
  if case .loaded(let file) = SettingsStore().load() { profiles = file.profiles } else { profiles = [] }
  let match = DesktopInstances.match(
    running, profiles: profiles, defaultDir: home + "/Library/Application Support/Claude", home: home)
  for instance in running {
    let dir = DesktopInstances.dataDir(
      instance.args, defaultDir: home + "/Library/Application Support/Claude", home: home)
    let profile = match.byProfile.first { $0.value == instance.pid }.flatMap { id in
      profiles.first { $0.id == id.key }?.name
    }
    print(
      "  pid \(instance.pid): data dir \(dir.map { ($0 as NSString).lastPathComponent } ?? "unreadable")"
        + " -> \(profile ?? "unassigned")")
  }
  print("  reader healthy: \(match.readerHealthy)")
}

// J. Live sessions per saved profile (W5).
print("\n## J. Live sessions per profile")
do {
  let profiles: [Profile]
  if case .loaded(let file) = SettingsStore().load() { profiles = file.profiles } else { profiles = [] }
  let running = ProcessTable.currentUser()
    .filter { $0.executablePath?.hasSuffix("/Contents/MacOS/Claude") == true }
    .map { DesktopInstances.Running(pid: $0.pid, args: $0.args) }
  let mains = DesktopInstances.match(
    running, profiles: profiles, defaultDir: home + "/Library/Application Support/Claude", home: home
  ).byProfile
  let start = Date()
  let map = SessionScanner.scan(profiles: profiles, home: home, desktopMains: mains)
  print("  pass took \(Int(Date().timeIntervalSince(start) * 1000)) ms")
  for profile in profiles {
    let sessions = map.sessions.filter { $0.profileID == profile.id }
    print(
      "  \(profile.name): \(sessions.count) (cli \(sessions.filter { !$0.isDesktopEmbedded }.count),"
        + " in Desktop \(sessions.filter(\.isDesktopEmbedded).count))")
  }
  print("  no profile: \(map.sessions.filter { $0.profileID == nil }.count)")
  print("  unmapped processes: \(map.unmapped)")
}

// K. Watched checkouts (W6): `crab-probe --watch <folder> --depth <n>`. Finds checkouts, then
// checks each main worktree's status against `git status --porcelain`. Prints counts and folder
// names only.
if let flag = CommandLine.arguments.firstIndex(of: "--watch"), flag + 1 < CommandLine.arguments.count {
  print("\n## K. Watched checkouts")
  let folder = CommandLine.arguments[flag + 1]
  let depth =
    CommandLine.arguments.firstIndex(of: "--depth").flatMap { Int(CommandLine.arguments[$0 + 1]) } ?? 1
  guard let reader = GitReader.locate(configured: nil) else {
    print("  git: not found")
    exit(0)
  }
  print("  git: \(reader.version) at \(reader.git)")
  var start = Date()
  let found = CheckoutFinder.find([WatchedFolder(path: folder, depth: depth)], reader: reader)
  print(
    "  find: \(found.checkouts.count) checkouts, \(found.problems.count) refused, \(Int(Date().timeIntervalSince(start) * 1000)) ms"
  )
  for (path, problem) in found.problems.sorted(by: { $0.key < $1.key }) {
    print("    refused \((path as NSString).lastPathComponent): \(problem.label)")
  }
  start = Date()
  var worktrees = 0
  var branches = 0
  for checkout in found.checkouts {
    if case .success(let list) = reader.worktrees(checkout.path) { worktrees += list.count }
    if case .success(let list) = reader.branches(checkout.path) { branches += list.count }
  }
  print(
    "  lists: \(worktrees) worktrees, \(branches) branches, \(Int(Date().timeIntervalSince(start) * 1000)) ms"
  )

  let targets = found.checkouts.filter { !$0.bare }
  let results = UnsafeMutableBufferPointer<Result<GitStatus, GitProblem>?>.allocate(capacity: targets.count)
  results.initialize(repeating: nil)
  start = Date()
  DispatchQueue.concurrentPerform(iterations: targets.count) { i in
    results[i] = reader.status(targets[i].path, cancel: nil)
  }
  print("  status, 4 at a time: \(Int(Date().timeIntervalSince(start) * 1000)) ms for \(targets.count)")
  var matched = 0
  var mismatched: [String] = []
  var unknown: [String: Int] = [:]
  for (i, checkout) in targets.enumerated() {
    guard case .success(let status) = results[i] else {
      if case .failure(let problem) = results[i] { unknown[problem.label, default: 0] += 1 }
      continue
    }
    let reference = ProcessRunner.run(
      reader.git, ["-C", checkout.path, "--no-optional-locks", "status", "--porcelain"], timeout: 30,
      environment: Git.environment(home: home))
    let lines = String(decoding: reference.stdout, as: UTF8.self).split(separator: "\n").count
    if lines == status.changedPaths {
      matched += 1
    } else {
      mismatched.append("\(checkout.name) \(status.changedPaths)≠\(lines)")
    }
  }
  print("  matches git status: \(matched)/\(targets.count)")
  if !mismatched.isEmpty { print("  mismatched: \(mismatched.joined(separator: ", "))") }
  if !unknown.isEmpty { print("  unknown: \(unknown)") }
  print("  live children after: \(ProcessRunner.liveChildren.count)")
}

// L. Listening ports (W7): libproc against `lsof -iTCP -sTCP:LISTEN` for the current user.
// Prints counts, ports and process names only.
print("\n## L. Listening ports")
do {
  var start = Date()
  let work = WorkScanner.scan(worktrees: [])
  print(
    "  pass: \(Int(Date().timeIntervalSince(start) * 1000)) ms, \(work.listeners.count) sockets, \(work.ports.count) ports"
  )
  start = Date()
  let lsof = ProcessRunner.run(
    "/usr/sbin/lsof", ["-nP", "-a", "-u", String(getuid()), "-iTCP", "-sTCP:LISTEN", "-F", "pn"], timeout: 30)
  print("  lsof: \(Int(Date().timeIntervalSince(start) * 1000)) ms, outcome \(lsof.outcome)")
  var expected: Set<String> = []
  var pid = ""
  for line in String(decoding: lsof.stdout, as: UTF8.self).split(separator: "\n") {
    if line.hasPrefix("p") { pid = String(line.dropFirst()) }
    if line.hasPrefix("n"), let port = line.split(separator: ":").last { expected.insert("\(pid)/\(port)") }
  }
  let ours = Set(work.listeners.map { "\($0.pid)/\($0.port)" })
  print("  pid/port pairs: libproc \(ours.count), lsof \(expected.count), equal: \(ours == expected)")
  let missing = expected.subtracting(ours).sorted()
  let extra = ours.subtracting(expected).sorted()
  if !missing.isEmpty { print("  only in lsof: \(missing)") }
  if !extra.isEmpty { print("  only in libproc: \(extra)") }
  for listener in work.ports.prefix(40) {
    print(
      "    :\(listener.port) \(work.entry(listener.pid)?.name ?? "?")\(listener.isLoopback ? "" : " (all interfaces)")"
    )
  }
}
