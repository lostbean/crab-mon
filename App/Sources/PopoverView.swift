import AppKit
import CrabMonCore
import CrabMonSystem
import SwiftUI
import UniformTypeIdentifiers

/// The dropdown (brief §5, UI): tabs, open warnings, then one card per account.
/// Which tab the popover shows.
@MainActor
final class PopoverNav: ObservableObject {
  @Published var tab = PopoverView.Tab.accounts
}

struct PopoverView: View {
  enum Tab: String, CaseIterable {
    case accounts = "Accounts"
    case projects = "Projects"
    case ports = "Ports"
    case system = "System"
    case diagnostics = "Diagnostics"
  }

  @ObservedObject var model: AppModel
  @ObservedObject var projects: ProjectsModel
  @ObservedObject var nav: PopoverNav
  let actions: PopoverActions
  private var tab: Tab {
    get { nav.tab }
    nonmutating set { nav.tab = newValue }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 2) {
        ForEach(Tab.allCases, id: \.self) { item in
          Button(item.rawValue) { tab = item }
            .buttonStyle(TabButtonStyle(selected: tab == item))
        }
        Spacer()
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          switch tab {
          case .accounts: AccountsTab(model: model, actions: actions) { tab = .diagnostics }
          case .projects: ProjectsTab(projects: projects, model: model)
          case .ports: PortsTab(projects: projects)
          case .system:
            SystemTab(model: model)
            SettingsSection(model: model, updates: actions.updates)
          case .diagnostics: DiagnosticsTab(model: model, projects: projects)
          }
        }
        .padding(12)
      }
      .frame(maxHeight: 520)
      .fixedSize(horizontal: false, vertical: true)
      Divider()
      HStack(spacing: 14) {
        Button("Profiles…", action: actions.profiles)
        Spacer()
        if tab == .projects {
          if !projects.checkouts.isEmpty { Button("Refresh", action: projects.popoverOpened) }
        } else if tab == .ports {
          Button("Refresh", action: projects.refreshPorts)
        } else if !model.pollingAccounts.isEmpty {
          Button("Refresh", action: model.refreshAll)
        }
        Button("Quit") { NSApp.terminate(nil) }
      }
      .buttonStyle(FooterButtonStyle())
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }
    .frame(width: 360)
    .font(.system(size: 13))
  }
}

/// Things the popover asks its owner to do: they open windows or alerts outside the popover.
struct PopoverActions {
  let discover: () -> Void
  let profiles: () -> Void
  let turnOnPolling: (AccountID) -> Void
  let rename: (AccountID) -> Void
  let updates: UpdateActions
}

/// "Check now", set once the updater exists; nil in builds that cannot update themselves.
@MainActor
final class UpdateActions {
  var checkUpdates: (() -> Void)?
}

// MARK: Accounts

struct AccountsTab: View {
  @ObservedObject var model: AppModel
  @EnvironmentObject var switcher: Switcher
  let actions: PopoverActions
  let showDiagnostics: () -> Void

  var body: some View {
    if model.offline && !model.pollingAccounts.isEmpty {
      Banner(
        icon: "wifi.slash", title: "You're offline", detail: "Usage figures resume when the network is back."
      )
      .padding(10)
      .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
    if let problem = switcher.problem {
      Banner(icon: "exclamationmark.triangle", title: "Couldn't switch", detail: problem)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }
    ForEach(switcher.match.unassigned.sorted(by: { $0.key < $1.key }), id: \.key) { _, dir in
      VStack(alignment: .leading, spacing: 6) {
        Banner(
          icon: "questionmark.app", title: "A Claude Desktop instance isn't in any profile",
          detail: "It runs on \((dir as NSString).lastPathComponent). Add it to a profile to switch to it.")
        Button("Find profiles", action: actions.discover).controlSize(.small).padding(.leading, 26)
      }
      .padding(10)
      .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
    if let problem = model.storeProblem {
      Banner(
        icon: "exclamationmark.triangle", title: problem, detail: "crab-mon is leaving the file as it is.")
    }
    ForEach(model.openWarnings, id: \.key) { warning in
      WarningBanner(model: model, warning: warning)
    }
    if model.profiles.isEmpty {
      EmptyProfiles(discover: actions.discover)
    }
    TimelineView(.periodic(from: .now, by: 30)) { context in
      VStack(spacing: 10) {
        ForEach(model.accounts, id: \.self) { account in
          if model.isPolling(account) {
            AccountCard(
              model: model, account: account, now: context.date, actions: actions,
              showDiagnostics: showDiagnostics)
          } else {
            QuietAccountRow(model: model, account: account, actions: actions)
          }
        }
        if !model.profilesWithoutAccount.isEmpty {
          QuietProfilesRow(model: model, profiles: model.profilesWithoutAccount)
        }
      }
    }
  }
}

struct AccountCard: View {
  @ObservedObject var model: AppModel
  let account: AccountID
  let now: Date
  let actions: PopoverActions
  let showDiagnostics: () -> Void

  @EnvironmentObject var switcher: Switcher

  var body: some View {
    let state = model.usage[account]
    let reading = state?.reading
    let inFront =
      switcher.frontmostProfile.map { id in model.profiles(on: account).contains { $0.id == id } } ?? false
    let color = model.profiles(on: account).first.map { Color(nsColor: model.color($0)) } ?? .secondary
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Circle().fill(color).frame(width: 8, height: 8)
        Text(model.label(account)).fontWeight(.semibold)
        if inFront {
          Text("In front").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.18)))
        }
        Spacer()
        if state?.inFlight == true {
          ProgressView().controlSize(.mini)
        } else if let reading {
          Text(Format.ago(reading.fetchedAt, now: now)).foregroundStyle(.secondary).font(.caption)
        }
        Menu {
          Button("Refresh now") { model.poll(account) }
          Button("Rename…") { actions.rename(account) }
          Divider()
          Button("Turn off usage polling") { model.setPolling(account, on: false) }
        } label: {
          Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
      }
      if let reading, reading.fiveHour != nil || reading.weekly != nil {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
          if let fiveHour = reading.fiveHour { UsageBar(label: "5-hour", window: fiveHour, color: color) }
          if let weekly = reading.weekly { UsageBar(label: "Week", window: weekly, color: color) }
          if let opus = reading.weeklyOpus { UsageBar(label: "Opus", window: opus, color: color) }
        }
        .opacity(Format.isStale(reading, now: now) || state?.problem != nil ? 0.55 : 1)
        PaceLine(reading: reading, samples: state?.fiveHourSamples ?? [], now: now)
      } else if state?.problem == nil {
        Text("Fetching usage…").foregroundStyle(.secondary).font(.caption)
      }
      if let problem = state?.problem {
        VStack(alignment: .leading, spacing: 2) {
          Text(problem.label.prefix(1).uppercased() + problem.label.dropFirst()).foregroundStyle(.orange)
          Text(problem.nextStep).foregroundStyle(.secondary)
          Button("Diagnostics", action: showDiagnostics).buttonStyle(.link)
        }
        .font(.caption)
      }
      ProfileChips(model: model, profiles: model.profiles(on: account))
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    .overlay(
      RoundedRectangle(cornerRadius: 10).strokeBorder(
        inFront ? color.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: inFront ? 1.5 : 1))
  }
}

struct UsageBar: View {
  let label: String
  let window: UsageReading.Window
  let color: Color

  var body: some View {
    GridRow {
      Text(label).foregroundStyle(.secondary).font(.caption).frame(width: 44, alignment: .leading)
      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.08))
          Capsule().fill(Format.tint(window.percent, base: color))
            .frame(width: max(4, geometry.size.width * min(window.percent, 100) / 100))
        }
      }
      .frame(height: 6)
      Text(String(format: "%.0f%%", window.percent)).monospacedDigit().font(.caption)
        .frame(width: 36, alignment: .trailing)
    }
  }
}

/// One plain line: when the limit is hit at this pace, else when the week resets.
struct PaceLine: View {
  let reading: UsageReading
  let samples: [Pace.Sample]
  let now: Date

  var body: some View {
    let fiveHour = reading.fiveHour.map { Pace.fiveHour($0, samples: samples, now: now) } ?? .unknown
    let weekly = reading.weekly.map { Pace.weekly($0, now: now) } ?? .unknown
    if case .limitAt(let at) = fiveHour {
      Text(at <= now ? "5-hour limit reached" : "5-hour limit \(Format.until(at, now: now)) at this pace")
        .foregroundStyle(.orange).font(.caption)
    } else if case .limitAt(let at) = weekly {
      Text(at <= now ? "Weekly limit reached" : "Weekly limit \(Format.until(at, now: now)) at this pace")
        .foregroundStyle(.orange).font(.caption)
    } else if let resets = reading.weekly?.resetsAt {
      Text("Week resets \(Format.until(resets, now: now))" + (weekly == .onPace ? " · on pace" : ""))
        .foregroundStyle(.secondary).font(.caption)
    }
  }
}

struct ProfileChips: View {
  @ObservedObject var model: AppModel
  @EnvironmentObject var switcher: Switcher
  let profiles: [Profile]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(profiles) { profile in
        let status = model.statuses[profile.id]
        let running = switcher.match.byProfile[profile.id] != nil
        HStack(spacing: 6) {
          Text(profile.name).foregroundStyle(.secondary).font(.caption)
            .fontWeight(switcher.frontmostProfile == profile.id ? .semibold : .regular)
          if profile.code != nil {
            Chip(icon: "terminal", text: "Code", status: status?.code, kind: status?.loginKind, model: model)
          }
          if profile.desktop != nil {
            Chip(icon: "macwindow", text: "Desktop", status: status?.desktop, kind: nil, model: model)
          }
          Spacer()
          if let hotkey = profile.hotkey {
            Text(hotkey.display).font(.caption).foregroundStyle(.secondary).monospacedDigit()
          }
          if profile.code != nil {
            Button {
              switcher.openTerminal(profile)
            } label: {
              Image(systemName: "apple.terminal")
            }
            .buttonStyle(.borderless).help("Open a terminal for \(profile.name)")
          }
          if profile.desktop != nil {
            Button {
              switcher.switchTo(profile)
            } label: {
              Image(systemName: running ? "arrow.up.forward.app" : "play.circle")
            }
            .buttonStyle(.borderless)
            .help(
              running
                ? "Switch to \(profile.name)'s Claude Desktop" : "Start \(profile.name)'s Claude Desktop")
          }
        }
      }
    }
  }
}

struct Chip: View {
  let icon: String
  let text: String
  let status: HalfStatus?
  let kind: LoginKind?
  let model: AppModel

  var body: some View {
    let warn = status?.isWarning == true
    let neutral = status == nil || status == .notChecked || kind == .apiKey || kind == .cloudProvider
    let tint: Color = warn ? .orange : neutral ? .secondary : .green
    Label(text, systemImage: icon)
      .font(.caption)
      .padding(.horizontal, 7)
      .padding(.vertical, 2)
      .foregroundStyle(tint)
      .background(Capsule().fill(tint.opacity(0.12)))
      .help(Format.describe(status, kind: kind, label: model.label))
  }
}

struct QuietAccountRow: View {
  @ObservedObject var model: AppModel
  let account: AccountID
  let actions: PopoverActions

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Circle().strokeBorder(Color.secondary, lineWidth: 1).frame(width: 8, height: 8)
        Text(model.label(account))
        Text(model.canPoll(account) ? "usage off" : "no usage for this login").foregroundStyle(.secondary)
          .font(.caption)
        Spacer()
        Menu {
          Button("Rename…") { actions.rename(account) }
        } label: {
          Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        if model.canPoll(account) {
          Button("Turn on") { actions.turnOnPolling(account) }.controlSize(.small)
        }
      }
      ProfileChips(model: model, profiles: model.profiles(on: account))
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .overlay(
      RoundedRectangle(cornerRadius: 10).strokeBorder(
        Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
  }
}

struct QuietProfilesRow: View {
  @ObservedObject var model: AppModel
  let profiles: [Profile]

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("No expected account").foregroundStyle(.secondary).font(.caption)
      ProfileChips(model: model, profiles: profiles)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
  }
}

struct WarningBanner: View {
  @ObservedObject var model: AppModel
  let warning: AccountWarning

  var body: some View {
    let name = model.profiles.first { $0.id == warning.profileID }?.name ?? "Profile"
    let text = warning.message(profileName: name, label: model.label)
    VStack(alignment: .leading, spacing: 6) {
      Banner(icon: "exclamationmark.triangle.fill", title: text.title, detail: text.fix)
      HStack(spacing: 6) {
        if case .mismatch(let actual) = warning.status {
          Button("Re-pin to \(model.label(actual))") { model.rePin(warning.profileID, to: actual) }
        }
        Button("Dismiss") { model.acknowledge(warning) }
      }
      .controlSize(.small)
      .padding(.leading, 26)
    }
    .padding(10)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
  }
}

struct Banner: View {
  let icon: String
  let title: String
  let detail: String

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: icon).foregroundStyle(.orange).frame(width: 18)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).fontWeight(.medium)
        if !detail.isEmpty { Text(detail).foregroundStyle(.secondary).font(.caption) }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct EmptyProfiles: View {
  let discover: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Set up your profiles").fontWeight(.semibold)
      Text("crab-mon looks for your Claude Code and Claude Desktop sign-ins and proposes a profile for each.")
        .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
      Button("Find profiles", action: discover).controlSize(.small)
    }
    .padding(.vertical, 6)
  }
}

// MARK: System

struct SystemTab: View {
  @ObservedObject var model: AppModel
  @State private var meter = CPUMeter()
  @State private var cpu: Double?
  @State private var memory: MemoryPages?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
        UsageBar(label: "CPU", window: .init(percent: cpu ?? 0, resetsAt: nil), color: .accentColor)
        if let memory {
          UsageBar(
            label: "Memory",
            window: .init(
              percent: memory.percentUsed(totalBytes: HostSampler.physicalMemory), resetsAt: nil),
            color: .accentColor)
        }
      }
      if let memory {
        let used =
          Double((memory.active + memory.wired + memory.compressed) * memory.pageSize) / 1_073_741_824
        Text(
          String(
            format: "%.1f of %.0f GB memory used", used, Double(HostSampler.physicalMemory) / 1_073_741_824)
        )
        .foregroundStyle(.secondary).font(.caption)
      }
    }
    // One sample every 2 s while the tab is shown; a timeline view re-ran its handlers on each
    // redraw, several times a second.
    .task {
      while !Task.isCancelled {
        sample()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  private func sample() {
    // State changes only when a value does: each change redraws the view, and the redraw must not
    // drive the next sample.
    if let ticks = HostSampler.cpuTicks() {
      let reading = meter.update(ticks, at: Date())
      if reading != cpu { cpu = reading }
    }
    let pages = HostSampler.memoryPages()
    if pages != memory { memory = pages }
  }
}

/// The closed list of settings (brief §5, UI).
struct SettingsSection: View {
  @ObservedObject var model: AppModel
  let updates: UpdateActions

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Divider().padding(.vertical, 4)
      Text("Settings").font(.caption).foregroundStyle(.secondary)
      HStack {
        Text("Fetch idle accounts every")
        Spacer()
        Stepper(
          "\(model.idlePollMinutes) min",
          value: Binding(get: { model.idlePollMinutes }, set: { model.idlePollMinutes = $0 }),
          in: PollCadence.idleRange, step: 5)
      }
      Text("Accounts with a live session or in front are fetched every 5 min.")
        .font(.caption).foregroundStyle(.secondary)
      Toggle(
        "Show CPU and memory in the menu bar",
        isOn: Binding(get: { model.showResourcesItem }, set: { model.showResourcesItem = $0 }))
      HStack {
        Text("Active means changed within")
        Spacer()
        Stepper(
          "\(model.activeDays) days",
          value: Binding(get: { model.activeDays }, set: { model.activeDays = $0 }),
          in: 1...90)
      }
      GitPathField(model: model)
      TerminalAppPicker(model: model)
      Toggle(
        "Notify me of warnings",
        isOn: Binding(get: { model.notifyWarnings }, set: { model.notifyWarnings = $0 }))
      if let check = updates.checkUpdates {
        HStack {
          Toggle(
            "Check for updates daily",
            isOn: Binding(get: { model.checkForUpdates }, set: { model.checkForUpdates = $0 }))
          Spacer()
          Button("Check now", action: check).controlSize(.small)
        }
      }
    }
  }
}

/// The apps macOS lists as able to open `.command` files; none is named here (brief §5, Launch and
/// switch).
struct TerminalAppPicker: View {
  @ObservedObject var model: AppModel
  @State private var apps: [(id: String, name: String)] = []
  @State private var defaultName = "default app"

  var body: some View {
    Picker(
      "Open profile terminals in",
      selection: Binding(get: { model.terminalApp ?? "" }, set: { model.terminalApp = $0.isEmpty ? nil : $0 })
    ) {
      Text("Default (\(defaultName))").tag("")
      ForEach(apps, id: \.id) { app in Text(app.name).tag(app.id) }
      if let chosen = model.terminalApp, !apps.contains(where: { $0.id == chosen }) {
        Text("\(chosen) (not installed)").tag(chosen)
      }
    }
    .pickerStyle(.menu)
    .onAppear(perform: load)
  }

  private func load() {
    guard let type = UTType(filenameExtension: "command") else { return }
    let workspace = NSWorkspace.shared
    if let url = workspace.urlForApplication(toOpen: type) { defaultName = Self.name(url) }
    var seen = Set<String>()
    apps = workspace.urlsForApplications(toOpen: type).compactMap { url in
      guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
      return (id, Self.name(url))
    }
    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  private static func name(_ url: URL) -> String {
    FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
  }
}

/// The git crab-mon uses (brief §5, Watched checkouts): automatic, one of the gits installed in
/// the places crab-mon looks, or any file chosen in an open panel that shows hidden files.
struct GitPathField: View {
  @ObservedObject var model: AppModel
  @State private var installed: [String] = []
  private static let choose = "\u{0}choose"

  var body: some View {
    Picker(
      "Git",
      selection: Binding(
        get: { model.gitPath },
        set: { choice in
          if choice == Self.choose { pick() } else { model.gitPath = choice }
        })
    ) {
      Text(installed.first.map { "Automatic (\(Self.source($0)))" } ?? "Automatic").tag("")
      Divider()
      ForEach(installed, id: \.self) { path in Text(Self.source(path)).tag(path) }
      if !model.gitPath.isEmpty, !installed.contains(model.gitPath) {
        Text(Self.source(model.gitPath)).tag(model.gitPath)
      }
      Divider()
      Text("Choose…").tag(Self.choose)
    }
    .pickerStyle(.menu)
    .help(
      ((model.gitPath.isEmpty ? installed.first : model.gitPath).map { "Uses \($0). " } ?? "")
        + "Automatic looks in Homebrew, /usr/local, Nix and Xcode's command line tools, in that order."
    )
    .task { installed = await Task.detached { GitReader.installed() }.value }
  }

  private static func source(_ path: String) -> String {
    GitLocator.source(of: path, home: NSHomeDirectory())
  }

  private func pick() {
    let panel = NSOpenPanel()
    panel.title = "Choose git"
    panel.prompt = "Use"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.showsHiddenFiles = true
    panel.treatsFilePackagesAsDirectories = true
    panel.directoryURL = URL(
      fileURLWithPath: (model.gitPath as NSString).deletingLastPathComponent.isEmpty
        ? "/usr/local/bin" : (model.gitPath as NSString).deletingLastPathComponent)
    NSApp.activate()
    guard panel.runModal() == .OK, let url = panel.url else { return }
    model.gitPath = url.path
  }
}

struct DiagnosticsTab: View {
  @ObservedObject var model: AppModel
  @ObservedObject var projects: ProjectsModel
  @EnvironmentObject var switcher: Switcher
  @State private var report = ""
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Redacted: your home folder shows as ~ and account IDs as short hashes.")
          .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button(copied ? "Copied" : "Copy diagnostics") {
          DiagnosticsBuilder.copy(report)
          copied = true
        }
        .controlSize(.small)
      }
      Text(report)
        .font(.system(size: 10, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .onAppear {
      report = DiagnosticsBuilder.report(
        model: model, switcher: switcher, projects: projects, safeMode: false)
    }
  }
}

// MARK: Styles and formatting

struct TabButtonStyle: ButtonStyle {
  let selected: Bool
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.callout)
      .fontWeight(selected ? .semibold : .regular)
      .foregroundStyle(selected ? .primary : .secondary)
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, 7)
      .padding(.vertical, 4)
      .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.primary.opacity(0.08) : .clear))
      .contentShape(Rectangle())
  }
}

struct FooterButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.caption)
      .foregroundStyle(configuration.isPressed ? .primary : .secondary)
      .contentShape(Rectangle())
  }
}

enum Format {
  static let staleAfter: TimeInterval = 10 * 60

  static func isStale(_ reading: UsageReading, now: Date) -> Bool {
    now.timeIntervalSince(reading.fetchedAt) > staleAfter
  }

  /// The bar keeps the account's color until 80%, then turns amber, and red from 95%.
  static func tint(_ percent: Double, base: Color) -> Color {
    percent >= 95 ? .red : percent >= 80 ? .orange : base
  }

  static func ago(_ date: Date, now: Date) -> String {
    let seconds = now.timeIntervalSince(date)
    if seconds < 60 { return "just now" }
    return short(seconds) + " ago"
  }

  static func until(_ date: Date, now: Date) -> String { "in " + short(date.timeIntervalSince(now)) }

  static func short(_ interval: TimeInterval) -> String {
    let minutes = Int(max(interval, 60) / 60)
    if minutes < 60 { return "\(minutes) min" }
    let hours = minutes / 60
    if hours < 48 {
      return minutes % 60 == 0 || hours >= 10 ? "\(hours) h" : "\(hours) h \(minutes % 60) min"
    }
    let days = hours / 24
    if days < 60 { return "\(days) d" }
    return days < 730 ? "\(days / 30) mo" : "\(days / 365) y"
  }

  static func describe(_ status: HalfStatus?, kind: LoginKind?, label: (AccountID) -> String) -> String {
    switch kind {
    case .apiKey: return "API key: no usage or account check"
    case .cloudProvider: return "Cloud provider: no usage or account check"
    default: break
    }
    switch status {
    case .none: return "Checking…"
    case .matches: return "On the expected account"
    case .mismatch(let id): return "On \(label(id)), not the expected account"
    case .signedOut: return "Signed out"
    case .missing: return "Folder missing"
    case .noExpectedAccount(let id):
      return id.map { "On \(label($0)); no expected account set" } ?? "No expected account"
    case .sharedWithDesktop: return "Shared with Desktop while its sessions run"
    case .notChecked: return "Not checked"
    }
  }
}
