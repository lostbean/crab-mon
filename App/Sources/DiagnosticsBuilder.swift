import AppKit
import CrabMonCore
import CrabMonSystem
import Security

/// Gathers the Diagnostics report from the running app (brief §5, Diagnostics). Built on demand:
/// when the Diagnostics tab opens or "Copy diagnostics" is used.
@MainActor
enum DiagnosticsBuilder {
  static func report(model: AppModel?, switcher: Switcher?, projects: ProjectsModel? = nil, safeMode: Bool)
    -> String
  {
    var input = DiagnosticsInput()
    input.home = NSHomeDirectory()
    input.safeMode = safeMode
    input.versions = versions(model: model, switcher: switcher, projects: projects)
    input.liveChildren = ProcessRunner.liveChildren
    if let own = OwnUsage.snapshot() {
      input.own = [
        ("CPU time", String(format: "%.2f s", own.cpuSeconds)),
        ("Memory footprint", String(format: "%.1f MB", Double(own.footprintBytes) / 1_048_576)),
        ("Wakeups", "\(own.wakeups)"),
      ]
    }
    guard let model else { return DiagnosticsReport.text(input) }
    input.sources = model.log
    if let problem = model.storeProblem { input.versions.append(("Settings", problem)) }

    let items = KeychainCatalog.claudeItems()
    let modified = Dictionary(items.map { ($0.service, $0.modified) }, uniquingKeysWith: { a, _ in a })
    let profileItems = Set(model.profiles.compactMap { $0.code?.keychainItem.service })
    input.orphanItems = items.filter {
      if case .configDir = $0.kind { return !profileItems.contains($0.service) }
      return false
    }.map { ($0.service, $0.modified) }

    input.profiles = model.profiles.map { profile in
      let status = model.statuses[profile.id]
      let item = profile.code?.keychainItem.service
      return DiagnosticsInput.ProfileLine(
        name: profile.name, configDirStrings: profile.code?.configDirStrings ?? [],
        codePath: profile.code?.path,
        keychainItem: item, keychainModified: item.flatMap { modified[$0] ?? nil },
        desktopDir: profile.desktop?.dataDir,
        expected: profile.expectedAccount, codeAccount: status?.codeAccount,
        desktopAccount: status?.desktopAccount,
        codeStatus: status?.code.map { describe($0) }, desktopStatus: status?.desktop.map { describe($0) },
        loginKind: status?.loginKind.rawValue ?? "unknown", hotkey: profile.hotkey?.display)
    }
    let names = Dictionary(model.profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    input.sessions = model.sessions.sessions.map {
      .init(
        pid: $0.pid, profile: $0.profileID.flatMap { names[$0] }, embedded: $0.isDesktopEmbedded, cwd: $0.cwd,
        status: $0.status, version: $0.version)
    }
    input.unmapped = model.sessions.unmapped
    input.defaultAccountHistory = model.defaultAccountHistory
    if let projects {
      input.checkouts = projects.checkouts.map { checkout in
        let list = projects.lists[checkout.id]
        var line =
          "\(checkout.path): \(checkout.bare ? "bare, " : "")\(list?.worktrees.count ?? 0) worktrees,"
          + " \(list?.branches.count ?? 0) branches"
        if let problem = list?.problem { line += ", lists: \(problem.label)" }
        if case .unknown(let problem) = projects.statuses[checkout.path] {
          line += ", status: \(problem.label)"
        }
        return line
      }
      input.checkouts += projects.folderProblems.sorted { $0.key < $1.key }.map {
        "\($0.key): \($0.value.label)"
      }
    }
    return DiagnosticsReport.text(input)
  }

  private static func describe(_ status: HalfStatus) -> String {
    switch status {
    case .matches: "matches"
    case .mismatch: "mismatch"
    case .signedOut: "signed out"
    case .missing: "missing"
    case .noExpectedAccount: "no expected account"
    case .sharedWithDesktop: "shared with Desktop"
    case .notChecked: "not checked"
    }
  }

  private static func versions(model: AppModel?, switcher: Switcher?, projects: ProjectsModel?) -> [(
    String, String
  )] {
    let git: String
    if let version = projects?.gitVersion {
      git = "\(version) at \(projects?.gitPath ?? "?")"
    } else {
      git = projects?.gitProblem?.label ?? "not used"
    }
    let info = Bundle.main.infoDictionary ?? [:]
    var result: [(String, String)] = [
      (
        "crab-mon",
        "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?")),"
          + " core \(CrabMonCore.version)"
      ),
      ("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
      ("Architecture", architecture()),
      ("Locale", Locale.current.identifier),
      ("Signing team", signingTeam() ?? "none (ad hoc)"),
      (
        "git",
        projects?.gitVersion.map { "\($0) at \(projects?.gitPath ?? "?")" }
          ?? (projects?.gitProblem?.label ?? "not used")
      ),
    ]
    if let app = switcher?.desktopApp {
      result.append(
        ("Claude Desktop", "\(app.version) at \(app.url.path)\(app.isRunningCopy ? ", running" : "")"))
    } else {
      result.append(("Claude Desktop", "not found"))
    }
    let cliVersions = Set(
      model?.sessions.sessions.filter { !$0.isDesktopEmbedded }.compactMap(\.version) ?? [])
    let embeddedVersions = Set(
      model?.sessions.sessions.filter(\.isDesktopEmbedded).compactMap(\.version) ?? [])
    result.append(
      (
        "Claude Code (CLI sessions)",
        cliVersions.isEmpty ? "none running" : cliVersions.sorted().joined(separator: ", ")
      ))
    result.append(
      (
        "Claude Code (in Desktop)",
        embeddedVersions.isEmpty ? "none running" : embeddedVersions.sorted().joined(separator: ", ")
      ))
    return result
  }

  private static func architecture() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
  }

  private static func signingTeam() -> String? {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
    var info: CFDictionary?
    guard
      SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        == errSecSuccess
    else { return nil }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
  }

  static func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}
