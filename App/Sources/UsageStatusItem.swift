import AppKit
import Combine
import CrabMonCore
import SwiftUI

/// Usage status item (brief §5, UI): a dot and the weekly % per opted-in account, tinted amber
/// from 80% and red from 95%; "off" when no account polls; ⚠︎ while a warning is open; then, when
/// shown, CPU and memory at its trailing end. Clicking it opens the popover.
@MainActor
final class UsageStatusItem: NSObject, NSPopoverDelegate {
  private let model: AppModel
  private let projects: ProjectsModel
  let nav = PopoverNav()
  private let switcher: Switcher
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let popover = NSPopover()
  private var shownTitle = NSAttributedString()
  private var resources: ResourcesSegment?
  /// The usage text, drawn through a layer like the resources segment, so both sit at known places.
  private let titleLayer = CATextLayer()
  private var appearanceObservation: NSKeyValueObservation?
  var onDiscover: (() -> Void)?
  var onProfiles: (() -> Void)?
  var onOpen: (() -> Void)?
  /// Set only in builds that can update themselves.
  var onCheckUpdates: (() -> Void)? {
    didSet { actionsBox.checkUpdates = onCheckUpdates }
  }
  private let actionsBox = UpdateActions()

  init(model: AppModel, switcher: Switcher, projects: ProjectsModel) {
    self.model = model
    self.projects = projects
    self.switcher = switcher
    super.init()
    item.autosaveName = "crab-mon.usage"
    if let button = item.button {
      button.wantsLayer = true
      titleLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
      button.layer?.addSublayer(titleLayer)
      appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
        MainActor.assumeIsolated {
          self?.shownTitle = NSAttributedString()
          self?.render()
        }
      }
    }
    item.button?.target = self
    item.button?.action = #selector(clicked)
    popover.behavior = .transient
    popover.animates = false
    popover.delegate = self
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
      rename: { [weak self] in self?.rename($0) }, updates: actionsBox)
    let hosting = NSHostingController(
      rootView: PopoverView(model: model, projects: projects, nav: nav, actions: actions).environmentObject(
        switcher))
    hosting.sizingOptions = .preferredContentSize
    popover.contentViewController = hosting
    render()
  }

  var button: NSStatusBarButton? { item.button }

  /// Shows or hides CPU and memory at the item's trailing end.
  func showResources(_ show: Bool) {
    if show, resources == nil, let button = item.button {
      resources = ResourcesSegment(button: button)
      applyLength()
    } else if !show, let segment = resources {
      segment.remove()
      resources = nil
      applyLength()
    }
  }

  /// The title's width plus the resources segment, so the segment never overlaps the title.
  private func applyLength() {
    let titleWidth = ceil(shownTitle.size().width)
    // 6 pt before the title and 4 pt after the last figure; the segment brings its own leading gap.
    item.length = 6 + titleWidth + (resources?.width ?? 0) + 4
    if let button = item.button {
      let height = Self.lineHeight
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      titleLayer.frame = CGRect(
        x: 6, y: (button.bounds.height - height) / 2, width: titleWidth + 2, height: height)
      CATransaction.commit()
    }
    resources?.layout()
    let parts = [shownTitle.string, resources?.accessibilityText ?? ""].filter { !$0.isEmpty }
    item.button?.setAccessibilityLabel("crab-mon: " + parts.joined(separator: ", "))
  }

  #if DEBUG
    /// Saves the open popover's content as a PNG, for visual checks.
    func snapshot(to path: String) {
      guard let view = popover.contentViewController?.view,
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { return }
      view.cacheDisplay(in: view.bounds, to: rep)
      try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
      NSLog(
        "%@",
        "crab-mon item: length \(item.length), bounds \(item.button?.bounds ?? .zero), "
          + (item.button?.layer?.sublayers ?? []).map { layer in
            let text = ((layer as? CATextLayer)?.string as? NSAttributedString)?.string
            let fill = layer.sublayers?.first.map { " fill \($0.frame)" } ?? ""
            return "[\(layer.frame) \(text ?? (layer.contents != nil ? "image" : "box"))\(fill)]"
          }.joined(separator: " "))
      // The status item too, layers included, next to it as <path>-item.png.
      if let button = item.button, let layer = button.layer {
        let scale: CGFloat = 4
        let size = CGSize(width: button.bounds.width * scale, height: button.bounds.height * scale)
        if let context = CGContext(
          data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        {
          let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
          let background = dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.96, alpha: 1)
          context.setFillColor(background)
          context.fill(CGRect(origin: .zero, size: size))
          context.scaleBy(x: scale, y: scale)
          layer.render(in: context)
          if let image = context.makeImage() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(
              to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-item.png")))
          }
        }
      }
    }
  #endif

  @objc private func clicked() { toggle(anchor: item.button, tab: nil) }

  /// Opens the popover under `anchor` (this item, or the Work item), optionally on a tab.
  func toggle(anchor: NSStatusBarButton?, tab: PopoverView.Tab?) {
    if popover.isShown {
      popover.performClose(nil)
      return
    }
    guard let anchor else { return }
    if let tab { nav.tab = tab }
    model.refreshAllIfOld()
    projects.popoverOpened()
    onOpen?()
    popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    popover.contentViewController?.view.window?.makeKey()
  }

  /// git processes still running for the popover are killed when it closes (brief §5, Isolation).
  func popoverDidClose(_ notification: Notification) { projects.popoverClosed() }

  // MARK: Title

  /// The menu bar font, shared with the resources segment so both sit on one line.
  static let font = NSFont.monospacedDigitSystemFont(
    ofSize: NSFont.systemFontSize(for: .small) + 1, weight: .regular)
  static let lineHeight = ceil(NSAttributedString(string: "0%●", attributes: [.font: font]).size().height)

  func render() {
    guard let button = item.button else { return }
    let font = Self.font
    let title = NSMutableAttributedString()
    func add(_ text: String, _ color: NSColor, front: Bool = false) {
      // The layer takes CGColors, resolved for the menu bar's light or dark appearance.
      var cgColor = color.cgColor
      button.effectiveAppearance.performAsCurrentDrawingAppearance { cgColor = color.cgColor }
      var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: cgColor]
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
    if model.mergeItems, model.showWorkItem, !model.file.watchedFolders.isEmpty {
      let totals = projects.totals
      add("  ⑂ \(totals.worktrees)·\(totals.branches)·\(totals.processes)", .labelColor)
    }
    // Redraw the menu bar only when the title changes: each change relayouts it.
    guard !title.isEqual(to: shownTitle) else { return }
    shownTitle = title
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    titleLayer.string = title
    CATransaction.commit()
    applyLength()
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
