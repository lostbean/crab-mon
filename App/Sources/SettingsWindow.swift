import AppKit
import CrabMonCore
import CrabMonSystem
import SwiftUI
import UniformTypeIdentifiers

/// Settings (brief §5, UI): one window with a toolbar of tabs, Profiles (name, color, hotkey, Open
/// terminal, remove, "Find profiles again") and General (the closed list of settings).
@MainActor
final class SettingsWindowController {
  enum Tab: Int, CaseIterable {
    case profiles, general

    var title: String { self == .profiles ? "Profiles" : "General" }
    var symbol: String { self == .profiles ? "person.2" : "gearshape" }
  }

  private var window: NSWindow?
  private var tabs: NSTabViewController?

  /// Opens the window on `tab`, or on the tab last shown when nil.
  func show(
    model: AppModel, switcher: Switcher, checkUpdates: (() -> Void)?, tab: Tab? = nil,
    discover: @escaping () -> Void
  ) {
    if window == nil {
      build(model: model, switcher: switcher, checkUpdates: checkUpdates, discover: discover)
    }
    if let tab { tabs?.selectedTabViewItemIndex = tab.rawValue }
    NSApp.activate()
    window?.makeKeyAndOrderFront(nil)
  }

  private func build(
    model: AppModel, switcher: Switcher, checkUpdates: (() -> Void)?, discover: @escaping () -> Void
  ) {
    let profiles = ProfilesView(model: model, switcher: switcher) { [weak self] in
      self?.window?.close()
      discover()
    }
    let general = GeneralSettingsView(model: model, checkUpdates: checkUpdates)
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    for (tab, controller) in [
      (Tab.profiles, NSHostingController(rootView: AnyView(profiles))),
      (Tab.general, NSHostingController(rootView: AnyView(general))),
    ] {
      // Each tab keeps its own size; the window resizes when the tab changes.
      controller.sizingOptions = []
      controller.preferredContentSize =
        tab == .profiles ? NSSize(width: 580, height: 440) : NSSize(width: 480, height: 640)
      controller.title = tab.title
      let item = NSTabViewItem(viewController: controller)
      item.label = tab.title
      item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
      tabs.addTabViewItem(item)
    }
    let window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.toolbarStyle = .preference
    window.isReleasedWhenClosed = false
    window.center()
    self.tabs = tabs
    self.window = window
  }

  #if DEBUG
    /// The window's content as a PNG, for visual checks.
    func snapshot(to path: String) {
      guard let window, let view = window.contentView?.superview else { return }
      // No focused field, so no selection highlight in the picture.
      window.makeFirstResponder(nil)
      view.displayIfNeeded()
      try? UsageStatusItem.opaquePNG(of: view)?.write(to: URL(fileURLWithPath: path))
    }
  #endif
}

struct ProfilesView: View {
  @ObservedObject var model: AppModel
  @ObservedObject var switcher: Switcher
  let findAgain: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Form {
        if model.profiles.isEmpty {
          Text("No profiles yet.").foregroundStyle(.secondary)
        }
        ForEach(model.profiles) { profile in
          Section { ProfileRow(model: model, switcher: switcher, profile: profile) }
        }
      }
      .formStyle(.grouped)
      Divider()
      HStack {
        Group {
          if let app = switcher.desktopApp {
            Text(
              "Claude Desktop \(app.version) at \(Self.tilde(app.url.path))"
                + (app.isRunningCopy ? " (running)" : ""))
          } else {
            Text("Claude Desktop isn't installed.")
          }
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        Spacer()
        Button("Find profiles again…", action: findAgain)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 12)
    }
  }

  /// A path under the home folder, written from `~`.
  static func tilde(_ path: String) -> String {
    let home = NSHomeDirectory()
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
  }
}

struct ProfileRow: View {
  @ObservedObject var model: AppModel
  @ObservedObject var switcher: Switcher
  let profile: Profile
  @State private var confirmRemove = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        ColorSwatch(model: model, profile: profile)
        NameField(placeholder: "Profile name", value: profile.name) { name in
          var edited = profile
          edited.name = name
          model.update(edited)
        }
        .frame(maxWidth: 200)
        Spacer()
        HotkeyRecorder(
          hotkey: profile.hotkey,
          refused: profile.hotkey.map { switcher.refusedHotkeys.contains($0) } ?? false,
          suspend: switcher.suspendHotkeys, resume: switcher.resumeHotkeys
        ) { hotkey in
          var edited = profile
          edited.hotkey = hotkey
          model.update(edited)
        }
      }
      HStack(spacing: 8) {
        Text(describe(profile)).font(.caption).foregroundStyle(.secondary)
        Spacer()
        if profile.code != nil {
          Button("Open terminal") { switcher.openTerminal(profile) }.controlSize(.small)
        }
        Button("Remove", role: .destructive) { confirmRemove = true }.controlSize(.small)
      }
    }
    .padding(.vertical, 4)
    .confirmationDialog("Remove \(profile.name)?", isPresented: $confirmRemove) {
      Button("Remove", role: .destructive) { model.remove(profile.id) }
    } message: {
      Text("crab-mon forgets this profile. Your Claude folders and sign-ins aren't touched.")
    }
  }

  private func describe(_ profile: Profile) -> String {
    var parts: [String] = []
    if let code = profile.code {
      parts.append(
        code.isDefault
          ? "Code: ~/.claude" : "Code: " + ProfilesView.tilde(code.configDirStrings.first ?? code.path))
    }
    if let desktop = profile.desktop {
      parts.append(
        desktop.isDefault ? "Desktop: default" : "Desktop: " + (desktop.dataDir as NSString).lastPathComponent
      )
    }
    if let account = profile.expectedAccount {
      let others = model.profiles(on: account).filter { $0.id != profile.id }.map(\.name)
      if !others.isEmpty { parts.append("Same account as " + others.joined(separator: ", ")) }
    } else {
      parts.append("No expected account")
    }
    return parts.joined(separator: " · ")
  }
}

/// A name that saves on Return, when the field loses focus, and when the window closes; an empty
/// name puts the saved one back.
struct NameField: View {
  let placeholder: String
  let value: String
  let commit: (String) -> Void
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    TextField(placeholder, text: $text)
      .labelsHidden()
      .textFieldStyle(.roundedBorder)
      .focused($focused)
      .onSubmit(save)
      .onChange(of: focused) {
        if !focused { save() }
      }
      .onAppear { text = value }
      .onChange(of: value) { text = value }
      .onDisappear(perform: save)
  }

  private func save() {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed == value {
      text = value
    } else {
      commit(trimmed)
    }
  }
}

/// The profile's color; a click opens the palette.
struct ColorSwatch: View {
  @ObservedObject var model: AppModel
  let profile: Profile
  @State private var open = false

  var body: some View {
    Button {
      open = true
    } label: {
      Circle().fill(Color(nsColor: model.color(profile))).frame(width: 16, height: 16)
        .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
    }
    .buttonStyle(.plain)
    .help("Color")
    .accessibilityLabel("Color")
    .popover(isPresented: $open, arrowEdge: .bottom) {
      HStack(spacing: 8) {
        ForEach(AppModel.colors.indices, id: \.self) { index in
          let selected = index == profile.colorIndex % AppModel.colors.count
          Button {
            var edited = profile
            edited.colorIndex = index
            model.update(edited)
            open = false
          } label: {
            Circle().fill(Color(nsColor: AppModel.colors[index])).frame(width: 18, height: 18)
              .overlay(Circle().strokeBorder(.primary, lineWidth: selected ? 2 : 0).padding(-3))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Color \(index + 1)\(selected ? ", selected" : "")")
        }
      }
      .padding(12)
    }
  }
}

/// Click, then press a combination with ⌘, ⌃ or ⌥. Esc cancels; Delete clears.
struct HotkeyRecorder: View {
  let hotkey: Hotkey?
  let refused: Bool
  let suspend: () -> Void
  let resume: () -> Void
  let set: (Hotkey?) -> Void
  @State private var recording = false
  @State private var monitor: Any?
  @State private var hint: String?

  var body: some View {
    HStack(spacing: 6) {
      if refused { Text("in use by another app").font(.caption).foregroundStyle(.orange) }
      if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
      Button(recording ? "Press keys…" : hotkey?.display ?? "Set hotkey") { recording ? stop() : start() }
        .controlSize(.small)
        .monospacedDigit()
      if hotkey != nil && !recording {
        Button {
          set(nil)
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.borderless).help("Clear hotkey")
      }
    }
    .onDisappear { stop() }
  }

  private func start() {
    recording = true
    hint = "Esc cancels"
    suspend()
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      MainActor.assumeIsolated {
        switch event.keyCode {
        case 53: stop()
        case 51, 117:
          set(nil)
          stop()
        default:
          if let hotkey = Hotkey(event: event) {
            set(hotkey)
            stop()
          } else {
            hint = "Add ⌘, ⌃ or ⌥"
          }
        }
      }
      return nil
    }
  }

  private func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    if recording { resume() }
    recording = false
    hint = nil
  }
}

/// The closed list of settings (brief §5, UI), grouped as System Settings groups its panes.
struct GeneralSettingsView: View {
  @ObservedObject var model: AppModel
  let checkUpdates: (() -> Void)?

  var body: some View {
    Form {
      Section {
        LabeledContent("Fetch idle accounts every") {
          Stepper(
            "\(model.idlePollMinutes) min",
            value: Binding(get: { model.idlePollMinutes }, set: { model.idlePollMinutes = $0 }),
            in: PollCadence.idleRange, step: 5)
        }
        Toggle(
          "Renew expired logins",
          isOn: Binding(get: { model.renewLogins }, set: { model.renewLogins = $0 }))
      } header: {
        Text("Usage")
      } footer: {
        Text(
          "Accounts with a live session or in front are fetched every 5 min. Renewing runs Claude Code's "
            + "own /usage command when a login has expired, about every 8 hours; it uses no tokens."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      Section("Menu bar") {
        Toggle(
          "Show CPU and memory",
          isOn: Binding(get: { model.showResourcesItem }, set: { model.showResourcesItem = $0 }))
      }
      Section("Projects") {
        LabeledContent("Active means changed within") {
          Stepper(
            "\(model.activeDays) days",
            value: Binding(get: { model.activeDays }, set: { model.activeDays = $0 }),
            in: 1...90)
        }
        GitPathField(model: model)
      }
      Section("Profiles") {
        TerminalAppPicker(model: model)
      }
      Section("Notifications and updates") {
        Toggle(
          "Notify me of warnings",
          isOn: Binding(get: { model.notifyWarnings }, set: { model.notifyWarnings = $0 }))
        if let checkUpdates {
          Toggle(
            "Check for updates daily",
            isOn: Binding(get: { model.checkForUpdates }, set: { model.checkForUpdates = $0 }))
          LabeledContent("") {
            Button("Check now", action: checkUpdates)
          }
        }
      }
    }
    .formStyle(.grouped)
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
