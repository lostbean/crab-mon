import AppKit
import CrabMonCore
import CrabMonSystem

/// Resources status item: whole-machine CPU and memory every 5 s (brief §5, UI and Sampling).
@MainActor
final class ResourcesStatusItem: NSObject, NSMenuDelegate {
  // Fixed width and monospaced digits: a changing width relayouts the whole menu bar, which made each
  // update cost ~30 ms of CPU (measured); the budget is < 0.5% of one core while closed.
  private let item = NSStatusBar.system.statusItem(withLength: 118)
  private let font = NSFont.monospacedDigitSystemFont(
    ofSize: NSFont.systemFontSize(for: .small) + 1, weight: .regular)
  private var previousTicks = HostSampler.cpuTicks()
  private var timer: Timer?
  private let detail = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  private var menuOpen = false
  private var shownTitle = ""
  private let textLayer = CATextLayer()
  private var appearanceObservation: NSKeyValueObservation?

  override init() {
    super.init()
    item.autosaveName = "crab-mon.resources"
    let menu = NSMenu()
    menu.addItem(detail)
    menu.addItem(.separator())
    menu.addItem(
      NSMenuItem(title: "Quit crab-mon", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    menu.delegate = self
    item.menu = menu
    if let button = item.button {
      button.wantsLayer = true
      textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
      textLayer.frame = button.bounds.insetBy(dx: 4, dy: 3)
      textLayer.alignmentMode = .center
      button.layer?.addSublayer(textLayer)
      appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.draw(self.shownTitle)
        }
      }
    }
    sample()
    let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.sample() }
    }
    timer.tolerance = 1
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// Draws the title through a CATextLayer: setting the button's title costs ~30 ms of CPU per
  /// update (measured), the layer ~1 ms, which keeps the closed-state budget (brief §3).
  private func draw(_ title: String) {
    guard let button = item.button else { return }
    var color = NSColor.labelColor.cgColor
    button.effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.labelColor.cgColor }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    textLayer.string = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
    CATransaction.commit()
    button.setAccessibilityLabel(title)
  }

  /// Takes the item out of the menu bar and stops sampling.
  func remove() {
    timer?.invalidate()
    timer = nil
    NSStatusBar.system.removeStatusItem(item)
  }

  func menuWillOpen(_ menu: NSMenu) {
    menuOpen = true
    sample()
  }

  func menuDidClose(_ menu: NSMenu) { menuOpen = false }

  private func sample() {
    guard let ticks = HostSampler.cpuTicks(), let pages = HostSampler.memoryPages() else {
      item.button?.title = "CPU – MEM –"
      return
    }
    let cpu = previousTicks.map { CPUTicks.percentBusy(from: $0, to: ticks) } ?? 0
    previousTicks = ticks
    let memory = pages.percentUsed(totalBytes: HostSampler.physicalMemory)
    // Redraw the menu bar only when the shown text changes.
    let title = String(format: "CPU %.0f%% MEM %.0f%%", cpu, memory)
    if title != shownTitle {
      shownTitle = title
      draw(title)
    }
    let usedGB = Double((pages.active + pages.wired + pages.compressed) * pages.pageSize) / 1_073_741_824
    let totalGB = Double(HostSampler.physicalMemory) / 1_073_741_824
    guard menuOpen else { return }
    detail.title = String(format: "CPU %.0f%% · Memory %.1f of %.0f GB", cpu, usedGB, totalGB)
  }
}
