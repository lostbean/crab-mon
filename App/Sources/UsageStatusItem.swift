import AppKit
import Combine
import CrabMonCore
import SwiftUI

/// Usage status item (brief §5, UI): a ring pair per opted-in account in its profile's color, the
/// outer ring the week and the inner one the 5-hour window, faded while stale, with a dot in the
/// middle, amber when either reaches 80% and red from 95%. The week's arc continues, fainter, to
/// where this pace ends the week, red when that is the limit, and a warning sign follows the rings
/// in the last 24 hours before running out or leaving much of the week unused;
/// one dashed ring when no account polls; ⚠︎ while a warning is open; then, when shown, CPU and
/// memory at its trailing end. No percentages: those are in the accessibility label and the
/// popover. Clicking it opens the popover.
@MainActor
final class UsageStatusItem: NSObject, NSPopoverDelegate {
  private let model: AppModel
  private let projects: ProjectsModel
  let nav = PopoverNav()
  private let switcher: Switcher
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let popover = NSPopover()
  private var resources: ResourcesSegment?
  /// What the usage part shows; layers change only when it does.
  private var shown: [Mark]?
  private var marks: [MarkLayers] = []
  private let warningLayer = CALayer()
  private var appearanceObservation: NSKeyValueObservation?
  var onDiscover: (() -> Void)?
  var onSettings: (() -> Void)?
  var onEditProfiles: (() -> Void)?
  var onOpen: (() -> Void)?

  init(model: AppModel, switcher: Switcher, projects: ProjectsModel) {
    self.model = model
    self.projects = projects
    self.switcher = switcher
    super.init()
    item.autosaveName = "crab-mon.usage"
    if let button = item.button {
      button.wantsLayer = true
      warningLayer.contentsGravity = .resizeAspect
      warningLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
      button.layer?.addSublayer(warningLayer)
      appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
        MainActor.assumeIsolated {
          self?.shown = nil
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
      settings: { [weak self] in
        self?.popover.performClose(nil)
        self?.onSettings?()
      },
      turnOnPolling: { [weak self] in self?.confirmPolling($0) },
      editProfiles: { [weak self] in
        self?.popover.performClose(nil)
        self?.onEditProfiles?()
      })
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

  /// The usage marks' width plus the resources segment, so the segment never overlaps them.
  private func applyLength() {
    // 6 pt before the first mark and `trailingPad` after the last one; the segment brings its own gap.
    item.length = 6 + usageWidth + (resources?.width ?? 0) + Self.trailingPad
    resources?.layout()
    let parts = [usageText, resources?.accessibilityText ?? ""].filter { !$0.isEmpty }
    item.button?.setAccessibilityLabel("crab-mon: " + parts.joined(separator: "; "))
  }

  #if DEBUG
    /// Saves the open popover's content as a PNG, for visual checks.
    private static var shotWindow: NSWindow?

    /// Shows the dropdown's content in a plain window on `tab`, for screenshots: a popover's
    /// translucent material and vibrant text don't survive a cached display, a window's do.
    func showInWindow(tab: PopoverView.Tab) {
      nav.tab = tab
      projects.popoverOpened()
      guard let content = popover.contentViewController else { return }
      popover.contentViewController = nil
      let window = NSWindow(contentViewController: content)
      window.styleMask = [.titled, .fullSizeContentView]
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
        window.standardWindowButton(button)?.isHidden = true
      }
      window.center()
      window.makeKeyAndOrderFront(nil)
      Self.shotWindow = window
    }

    func snapshotWindow(to path: String) {
      guard let view = Self.shotWindow?.contentView?.superview else { return }
      try? Self.opaquePNG(of: view)?.write(to: URL(fileURLWithPath: path))
    }

    /// The view drawn over its window's background color: a cached display leaves out the
    /// popover's translucent material, so dark content would land on a clear backdrop.
    static func opaquePNG(of view: NSView) -> Data? {
      guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
      view.cacheDisplay(in: view.bounds, to: rep)
      let dark =
        (NSApp.appearance ?? view.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      let image = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh), flipped: false) {
        rect in
        (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
        rect.fill()
        rep.draw(in: rect)
        return true
      }
      guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
      return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    func snapshot(to path: String) {
      guard let view = popover.contentViewController?.view else { return }
      try? Self.opaquePNG(of: view)?.write(to: URL(fileURLWithPath: path))
      NSLog(
        "%@",
        "crab-mon item: \(item.button?.accessibilityLabel() ?? ""), length \(item.length), bounds \(item.button?.bounds ?? .zero), "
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
          let dark =
            (NSApp.appearance ?? button.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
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

  /// Opens the popover under `anchor`, optionally on a tab.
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

  // MARK: Usage marks

  /// The gap between accounts, and before the resources segment.
  static let gap: CGFloat = 7
  /// The space after the item's last mark.
  static let trailingPad: CGFloat = 4
  /// One account's ring pair, in points.
  private static let markSize: CGFloat = 16
  private static let warningSize: CGFloat = 13
  private static let signSize: CGFloat = 11
  /// Between an account's rings and its sign: closer than `gap`, so the sign reads as theirs.
  private static let signGap: CGFloat = 3

  /// The warning sign after an account's rings.
  private enum Sign: Equatable { case runningOut, unused }

  /// One account as the item shows it.
  private struct Mark: Equatable {
    let label: String
    let color: NSColor
    let weekly: Double?
    let fiveHour: Double?
    /// Stale: the profile's color, faded.
    let dim: Bool
    /// The reading has no 5-hour window, as on plans without one: only the week's ring is drawn.
    var weekOnly: Bool { weekly != nil && fiveHour == nil }
    /// The fuller window's percentage, while the reading is current.
    var peak: Double { dim ? 0 : max(weekly ?? 0, fiveHour ?? 0) }
    /// Where this pace ends the week, in whole percent so small drifts don't redraw; none while stale.
    let weekEnd: Int?
    /// The week's forecast is the limit, or too close to it.
    let weekRunsOut: Bool
    let sign: Sign?
    /// The frontmost profile's account, underlined (brief §5, UI).
    let front: Bool
  }

  @MainActor private struct MarkLayers {
    let outer = RingLayer(radius: 7, lineWidth: 2)
    let inner = RingLayer(radius: 3.5, lineWidth: 2)
    let dot = CALayer()
    let sign = CALayer()
    let underline = CALayer()
    var all: [CALayer] { [outer.layer, inner.layer, dot, sign, underline] }
  }

  private var showsWarning = false

  private var usageWidth: CGFloat {
    let count = CGFloat(max(shown?.count ?? 1, 1))
    let signs = CGFloat((shown ?? []).count { $0.sign != nil })
    return (showsWarning ? Self.warningSize + Self.gap : 0) + count * Self.markSize + (count - 1) * Self.gap
      + signs * (Self.signGap + Self.signSize)
  }

  private var usageText: String {
    var parts: [String] = showsWarning ? ["warning"] : []
    guard let shown, !shown.isEmpty else { return (parts + ["usage off"]).joined(separator: ", ") }
    for mark in shown {
      let week = mark.weekly.map { "week \(Int($0.rounded()))%" } ?? "week unknown"
      let hours =
        mark.weekOnly ? "" : mark.fiveHour.map { ", 5 hours \(Int($0.rounded()))%" } ?? ", 5 hours unknown"
      let pace =
        switch mark.sign {
        case .runningOut: ", warning: running out within a day at this pace"
        case .unused: ", warning: much of the week unused at its reset within a day"
        case nil: mark.weekEnd.map { ", heading for \(min($0, 100))% at the week's reset" } ?? ""
        }
      parts.append("\(mark.label) \(week)\(hours)\(pace)\(mark.dim ? ", stale" : "")")
    }
    return parts.joined(separator: ", ")
  }

  func render() {
    let accounts = model.pollingAccounts
    let now = Date()
    let next = accounts.map { account -> Mark in
      let state = model.usage[account]
      let reading = state?.reading
      let stale = model.isStale(account, now: now)
      let outlook =
        stale ? nil : reading.map { Pace.Outlook($0, samples: state?.fiveHourSamples ?? [], now: now) }
      return Mark(
        label: model.label(account),
        color: model.profiles(on: account).first.map(model.color) ?? .secondaryLabelColor,
        weekly: reading?.weekly?.percent, fiveHour: reading?.fiveHour?.percent,
        dim: stale,
        weekEnd: outlook?.weekEnd.map { Int($0.rounded()) },
        weekRunsOut: outlook?.weekly.runsOut ?? false,
        sign: outlook?.finding.flatMap { $0.soon ? ($0.runningOut ? .runningOut : .unused) : nil },
        front: switcher.frontmostProfile.map { id in model.profiles(on: account).contains { $0.id == id } }
          ?? false)
    }
    let warning = !model.openWarnings.isEmpty
    // Redraw only when something shown changes; a width change relayouts the menu bar.
    guard next != shown || warning != showsWarning else { return }
    shown = next
    showsWarning = warning
    draw()
    applyLength()
  }

  private func draw() {
    guard let button = item.button, let shown else { return }
    let wanted = max(shown.count, 1)
    while marks.count < wanted {
      let layers = MarkLayers()
      for layer in layers.all { button.layer?.addSublayer(layer) }
      marks.append(layers)
    }
    while marks.count > wanted {
      let layers = marks.removeLast()
      for layer in layers.all { layer.removeFromSuperlayer() }
    }
    let bounds = button.bounds
    let flipped = button.isFlipped
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    var x: CGFloat = 6
    warningLayer.isHidden = !showsWarning
    if showsWarning {
      warningLayer.contents = Self.symbol(
        "exclamationmark.triangle", size: Self.warningSize, color: .systemOrange, in: button)
      warningLayer.frame = CGRect(
        x: x, y: (bounds.height - Self.warningSize) / 2, width: Self.warningSize, height: Self.warningSize)
      x += Self.warningSize + Self.gap
    }
    for (index, layers) in marks.enumerated() {
      let mark = shown.indices.contains(index) ? shown[index] : nil
      let center = CGPoint(x: x + Self.markSize / 2, y: bounds.midY)
      layers.outer.place(center: center, flipped: flipped)
      layers.inner.place(center: center, flipped: flipped)
      var outer = NSColor.secondaryLabelColor.cgColor
      var dot: CGColor?
      var track = outer
      var front = outer
      var forecast = outer
      button.effectiveAppearance.performAsCurrentDrawingAppearance {
        if let mark { outer = (mark.dim ? mark.color.withAlphaComponent(0.45) : mark.color).cgColor }
        dot = RingLayer.warning(mark?.peak ?? 0)?.cgColor
        track = NSColor.labelColor.withAlphaComponent(0.22).cgColor
        front = NSColor.labelColor.cgColor
        forecast =
          (mark?.weekRunsOut == true ? .systemRed : (mark?.color ?? .clear).withAlphaComponent(0.5))
          .cgColor
      }
      // No account polls: one dashed ring.
      layers.outer.set(level: mark?.weekly.map { $0 / 100 }, color: outer, track: track)
      layers.outer.setForecast(mark?.weekEnd.map { Double($0) / 100 }, color: forecast)
      layers.inner.set(level: mark?.fiveHour.map { $0 / 100 }, color: outer, track: track)
      layers.inner.layer.isHidden = mark?.weekOnly ?? true
      let dotSize: CGFloat = 3
      layers.dot.isHidden = dot == nil
      layers.dot.backgroundColor = dot
      layers.dot.cornerRadius = dotSize / 2
      layers.dot.frame = CGRect(
        x: center.x - dotSize / 2, y: center.y - dotSize / 2, width: dotSize, height: dotSize)
      layers.underline.isHidden = mark?.front != true
      layers.underline.backgroundColor = front
      layers.underline.cornerRadius = 0.75
      layers.underline.frame = CGRect(
        x: x + 3, y: flipped ? bounds.maxY - 1.5 : 0, width: Self.markSize - 6, height: 1.5)
      x += Self.markSize
      layers.sign.isHidden = mark?.sign == nil
      if let sign = mark?.sign {
        // Not amber, which is also a profile color and the color of the leading ⚠︎.
        layers.sign.contents = Self.symbol(
          "exclamationmark.triangle.fill", size: Self.signSize,
          color: sign == .runningOut ? .systemRed : .labelColor, in: button)
        layers.sign.contentsGravity = .resizeAspect
        layers.sign.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layers.sign.frame = CGRect(
          x: x + Self.signGap, y: (bounds.height - Self.signSize) / 2, width: Self.signSize,
          height: Self.signSize)
        x += Self.signGap + Self.signSize
      }
      x += Self.gap
    }
    CATransaction.commit()
  }

  /// A symbol as an image for a layer of `size` points, in the button's appearance and at the
  /// screen's scale. Tinting the plain symbol keeps a filled triangle's exclamation mark cut out,
  /// which a palette color would fill.
  private static func symbol(_ name: String, size: CGFloat, color: NSColor, in button: NSStatusBarButton)
    -> CGImage?
  {
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let configuration = NSImage.SymbolConfiguration(pointSize: (size - 2) * scale, weight: .regular)
    guard
      let plain = NSImage(systemSymbolName: name, accessibilityDescription: "Warning")?
        .withSymbolConfiguration(configuration)
    else { return nil }
    var image: CGImage?
    button.effectiveAppearance.performAsCurrentDrawingAppearance {
      let tinted = NSImage(size: plain.size, flipped: false) { rect in
        plain.draw(in: rect)
        color.setFill()
        rect.fill(using: .sourceAtop)
        return true
      }
      image = tinted.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    return image
  }

  // MARK: Alerts

  private func confirmPolling(_ account: AccountID) {
    popover.performClose(nil)
    let alert = NSAlert()
    alert.messageText = "Turn on usage polling for \(model.label(account))?"
    alert.informativeText = """
      crab-mon first reads the figures Claude Desktop saves on this Mac. When those are not current, it \
      reads this account's Claude Code token from the Keychain and asks Anthropic's usage endpoint, \
      the one Claude Code's /usage uses: at most every 5 minutes, up to 288 requests a day. \
      Every profile on this account shares this switch.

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
}
