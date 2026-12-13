import AppKit
import Combine
import CrabMonCore
import SwiftUI

/// Usage status item (brief §5, UI): a dot and the weekly % per opted-in account, tinted amber
/// from 80% and red from 95%; "off" when no account polls; ⚠︎ while a warning is open.
/// Clicking it opens the popover.
@MainActor
final class UsageStatusItem: NSObject {
  private let model: AppModel
  private let switcher: Switcher
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let popover = NSPopover()
  private var shownTitle = NSAttributedString()
  var onDiscover: (() -> Void)?
  var onProfiles: (() -> Void)?

  init(model: AppModel, switcher: Switcher) {
    self.model = model
    self.switcher = switcher
    super.init()
    item.autosaveName = "crab-mon.usage"
    item.button?.target = self
    item.button?.action = #selector(toggle)
    popover.behavior = .transient
    popover.animates = false
    let actions = PopoverActions(
      discover: { [weak self] in
        self?.popover.performClose(nil)
        self?.onDiscover?()
      },
      profiles: { [weak self] in
        self?.popover.performClose(nil)
        self?.onProfiles?()
      },
      turnOnPolling: { [weak self] in self?.confirmPolling($0) },
      rename: { [weak self] in self?.rename($0) })
    let hosting = NSHostingController(
      rootView: PopoverView(model: model, actions: actions).environmentObject(switcher))
    hosting.sizingOptions = .preferredContentSize
    popover.contentViewController = hosting
    render()
  }

  @objc private func toggle() {
    if popover.isShown {
      popover.performClose(nil)
      return
    }
    guard let button = item.button else { return }
    model.refreshAllIfOld()
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    popover.contentViewController?.view.window?.makeKey()
  }

  // MARK: Title

  func render() {
    guard let button = item.button else { return }
    let font = NSFont.monospacedDigitSystemFont(
      ofSize: NSFont.systemFontSize(for: .small) + 1, weight: .regular)
    let title = NSMutableAttributedString()
    func add(_ text: String, _ color: NSColor, front: Bool = false) {
      var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
      // The frontmost profile's account is underlined (brief §5, UI).
      if front { attributes[.underlineStyle] = NSUnderlineStyle.thick.rawValue }
      title.append(NSAttributedString(string: text, attributes: attributes))
    }
    if !model.openWarnings.isEmpty { add("⚠︎ ", .systemOrange) }
    let accounts = model.pollingAccounts
    if accounts.isEmpty { add("◌ off", .secondaryLabelColor) }
    for (index, account) in accounts.enumerated() {
      if index > 0 { add("  ", .labelColor) }
      let state = model.usage[account]
      let dot = model.profiles(on: account).first.map(model.color) ?? .secondaryLabelColor
      let front =
        switcher.frontmostProfile.map { id in model.profiles(on: account).contains { $0.id == id } } ?? false
      add("●", dot)
      guard let reading = state?.reading, let weekly = reading.weekly else {
        add(" –", .secondaryLabelColor, front: front)
        continue
      }
      let dim = state?.problem != nil || Format.isStale(reading, now: Date())
      let color: NSColor =
        dim
        ? .secondaryLabelColor
        : weekly.percent >= 95 ? .systemRed : weekly.percent >= 80 ? .systemOrange : .labelColor
      add(String(format: " %.0f%%", weekly.percent), color, front: front)
    }
    // Redraw the menu bar only when the title changes: each change relayouts it.
    guard !title.isEqual(to: shownTitle) else { return }
    shownTitle = title
    button.attributedTitle = title
    button.setAccessibilityLabel("crab-mon usage: " + title.string)
  }

  // MARK: Alerts

  private func confirmPolling(_ account: AccountID) {
    popover.performClose(nil)
    let alert = NSAlert()
    alert.messageText = "Turn on usage polling for \(model.label(account))?"
    alert.informativeText = """
      crab-mon reads this account's Claude Code token from the Keychain and asks Anthropic's usage \
      endpoint, the one Claude Code's /usage uses, for your limits: every 5 minutes while on, up to \
      288 requests a day. Every profile on this account shares this switch.

      This endpoint is undocumented. Using a subscription token outside Claude Code may break \
      Anthropic's consumer terms, and the realistic consequence is action against the account. \
      You can turn polling off at any time; with it off, crab-mon sends nothing.
      """
    alert.addButton(withTitle: "Turn on")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate()
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    model.setPolling(account, on: true)
  }

  private func rename(_ account: AccountID) {
    popover.performClose(nil)
    let alert = NSAlert()
    alert.messageText = "Rename account"
    alert.informativeText = "This name is shown instead of the account's ID."
    let field = NSTextField(string: model.file.label(for: account))
    field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
    alert.accessoryView = field
    alert.addButton(withTitle: "Rename")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    NSApp.activate()
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    model.rename(account, to: field.stringValue)
  }
}
