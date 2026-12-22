import AppKit
import CrabMonCore
import CrabMonSystem
import SwiftUI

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
          case .system: SystemTab(model: model)
          case .diagnostics: DiagnosticsTab(model: model, projects: projects)
          }
        }
        .padding(12)
      }
      .frame(maxHeight: 520)
      .fixedSize(horizontal: false, vertical: true)
      Divider()
      HStack(spacing: 14) {
        Button("Settings…", action: actions.settings)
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
  let settings: () -> Void
  let turnOnPolling: (AccountID) -> Void
  let editProfiles: () -> Void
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
          Button("Refresh now") { model.poll(account, evenIfHeld: true) }
          Button("Edit profile…", action: actions.editProfiles)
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
        let stale = model.isStale(account, now: now)
        let outlook = Pace.Outlook(reading, samples: state?.fiveHourSamples ?? [], now: now)
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
          if let fiveHour = reading.fiveHour { UsageBar(label: "5-hour", window: fiveHour, color: color) }
          if let weekly = reading.weekly {
            UsageBar(
              label: "Week", window: weekly, color: color, forecast: stale ? nil : outlook.weekEnd,
              runsOut: outlook.weekly.runsOut)
          }
          if let opus = reading.weeklyOpus { UsageBar(label: "Opus", window: opus, color: color) }
        }
        .opacity(stale ? 0.55 : 1)
        PaceLine(reading: reading, outlook: outlook, now: now)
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
      ProfileChips(model: model, profiles: model.profiles(on: account), namedByCard: true)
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
  /// Where the current pace ends the window, in percent: the bar continues there, fainter, or red
  /// when the window runs out.
  var forecast: Double?
  var runsOut = false

  var body: some View {
    GridRow {
      Text(label).foregroundStyle(.secondary).font(.caption).frame(width: 44, alignment: .leading)
      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.08))
          if let forecast, forecast > window.percent {
            Capsule().fill(runsOut ? Color.red : color.opacity(0.4))
              .frame(width: max(4, geometry.size.width * min(forecast, 100) / 100))
          }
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

/// One plain line: how this pace ends a window that runs out or goes largely unused, else when the
/// week resets. It carries the menu bar's warning sign when that is less than 24 hours away.
struct PaceLine: View {
  let reading: UsageReading
  let outlook: Pace.Outlook
  let now: Date

  var body: some View {
    let resets = reading.weekly?.resetsAt.map { Format.until($0, now: now) }
    Group {
      if let finding = outlook.finding {
        HStack(spacing: 4) {
          if finding.soon { Image(systemName: "exclamationmark.triangle.fill") }
          Text(text(finding))
        }
        .foregroundStyle(finding.runningOut ? Color.red : .primary)
      } else if let resets {
        Text("Week resets \(resets)" + (outlook.weekly == .onPace ? " · on pace" : ""))
          .foregroundStyle(.secondary)
      }
    }
    .font(.caption)
  }

  private func text(_ finding: Pace.Outlook.Finding) -> String {
    let week = finding.window == .week
    let window = week ? reading.weekly : reading.fiveHour
    let resets = window?.resetsAt.map { " · resets \(Format.until($0, now: now))" } ?? ""
    switch finding.pace {
    case .limitAt(let at):
      let name = week ? "Weekly" : "5-hour"
      return at <= now ? "\(name) limit reached" : "\(name) limit \(Format.until(at, now: now)) at this pace"
    case .tight(let left):
      return "Only \(Int(left.rounded()))% of the \(week ? "week" : "5 hours") to spare at this pace\(resets)"
    case .unused(let left):
      return "About \(Int(left.rounded()))% of the week unused at this pace\(resets)"
    case .onPace, .unknown: return ""
    }
  }
}

struct ProfileChips: View {
  @ObservedObject var model: AppModel
  @EnvironmentObject var switcher: Switcher
  let profiles: [Profile]
  /// The profiles share an account whose card is titled by their names.
  var namedByCard = false

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(profiles) { profile in
        let status = model.statuses[profile.id]
        let running = switcher.match.byProfile[profile.id] != nil
        HStack(spacing: 6) {
          // A card titled by its only profile doesn't repeat the name.
          if !(namedByCard && profiles.count == 1) {
            Text(profile.name).foregroundStyle(.secondary).font(.caption)
              .fontWeight(switcher.frontmostProfile == profile.id ? .semibold : .regular)
          }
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
          Button("Edit profile…", action: actions.editProfiles)
        } label: {
          Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        if model.canPoll(account) {
          Button("Turn on") { actions.turnOnPolling(account) }.controlSize(.small)
        }
      }
      ProfileChips(model: model, profiles: model.profiles(on: account), namedByCard: true)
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
