import AppKit
import CrabMonCore
import SwiftUI

/// The profile editor: name, color, hotkey, Open terminal, remove; "Find profiles again" runs
/// discovery (brief §5, Profiles, Launch and switch).
@MainActor
final class ProfilesWindowController {
  private var window: NSWindow?

  func show(model: AppModel, switcher: Switcher, discover: @escaping () -> Void) {
    if let window {
      NSApp.activate()
      window.makeKeyAndOrderFront(nil)
      return
    }
    let view = ProfilesView(model: model, switcher: switcher) { [weak self] in
      self?.window?.close()
      discover()
    }
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.title = "crab-mon profiles"
    window.styleMask = [.titled, .closable, .resizable]
    window.setContentSize(NSSize(width: 560, height: 420))
    window.isReleasedWhenClosed = false
    window.center()
    self.window = window
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }
}

struct ProfilesView: View {
  @ObservedObject var model: AppModel
  @ObservedObject var switcher: Switcher
  let findAgain: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.profiles.isEmpty {
        Text("No profiles yet.").foregroundStyle(.secondary)
      }
      ScrollView {
        VStack(spacing: 10) {
          ForEach(model.profiles) { profile in
            ProfileRow(model: model, switcher: switcher, profile: profile)
          }
        }
      }
      if let app = switcher.desktopApp {
        Text("Claude Desktop \(app.version) at \(app.url.path)\(app.isRunningCopy ? " (running)" : "")")
          .font(.caption).foregroundStyle(.secondary)
      } else {
        Text("Claude Desktop isn't installed.").font(.caption).foregroundStyle(.secondary)
      }
      HStack {
        Button("Find profiles again…", action: findAgain)
        Spacer()
      }
    }
    .padding(16)
    .frame(minWidth: 520, minHeight: 360)
  }
}

struct ProfileRow: View {
  @ObservedObject var model: AppModel
  @ObservedObject var switcher: Switcher
  let profile: Profile
  @State private var name = ""
  @State private var confirmRemove = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Menu {
          ForEach(AppModel.colors.indices, id: \.self) { index in
            Button {
              var edited = profile
              edited.colorIndex = index
              model.update(edited)
            } label: {
              Label(
                "Color \(index + 1)",
                systemImage: index == profile.colorIndex % AppModel.colors.count ? "checkmark" : "")
            }
          }
        } label: {
          Circle().fill(Color(nsColor: model.color(profile))).frame(width: 14, height: 14)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        TextField("Name", text: $name, onCommit: commitName).frame(maxWidth: 180)
          .onAppear { name = profile.name }
          .onChange(of: profile.name) { name = profile.name }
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
    .padding(10)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    .confirmationDialog("Remove \(profile.name)?", isPresented: $confirmRemove) {
      Button("Remove", role: .destructive) { model.remove(profile.id) }
    } message: {
      Text("crab-mon forgets this profile. Your Claude folders and sign-ins aren't touched.")
    }
  }

  private func commitName() {
    let trimmed = name.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else {
      name = profile.name
      return
    }
    var edited = profile
    edited.name = trimmed
    model.update(edited)
  }

  private func describe(_ profile: Profile) -> String {
    var parts: [String] = []
    if let code = profile.code {
      parts.append(code.isDefault ? "Code: ~/.claude" : "Code: " + (code.configDirStrings.first ?? code.path))
    }
    if let desktop = profile.desktop {
      parts.append(
        desktop.isDefault ? "Desktop: default" : "Desktop: " + (desktop.dataDir as NSString).lastPathComponent
      )
    }
    parts.append(profile.expectedAccount.map { "Account: " + model.label($0) } ?? "No expected account")
    return parts.joined(separator: " · ")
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
