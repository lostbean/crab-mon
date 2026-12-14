import AppKit
import CrabMonCore
import CrabMonSystem

/// CPU and memory, every 5 s, drawn at the trailing end of the Usage item (brief §5, UI and
/// Sampling). It draws through a CATextLayer: setting a status button's title costs ~30 ms of CPU
/// per update (measured), the layer ~1 ms, which keeps the closed-state budget (brief §3). The
/// Usage item's title, which changes rarely, keeps the leading part.
@MainActor
final class ResourcesSegment {
  static let width: CGFloat = 112
  private weak var button: NSStatusBarButton?
  private let font = NSFont.monospacedDigitSystemFont(
    ofSize: NSFont.systemFontSize(for: .small) + 1, weight: .regular)
  private var previousTicks = HostSampler.cpuTicks()
  private var timer: Timer?
  private var shownTitle = ""
  private let textLayer = CATextLayer()
  private var appearanceObservation: NSKeyValueObservation?

  init(button: NSStatusBarButton) {
    self.button = button
    button.wantsLayer = true
    textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
    textLayer.alignmentMode = .right
    button.layer?.addSublayer(textLayer)
    appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.draw(self.shownTitle)
      }
    }
    layout()
    sample()
    let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.sample() }
    }
    timer.tolerance = 1
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// Places the text in the trailing `width` points of the button.
  func layout() {
    guard let button else { return }
    let bounds = button.bounds
    let height = font.ascender - font.descender + 2
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    textLayer.frame = CGRect(
      x: bounds.maxX - Self.width, y: (bounds.height - height) / 2, width: Self.width - 6, height: height)
    CATransaction.commit()
  }

  /// Stops sampling and takes the text out of the button.
  func remove() {
    timer?.invalidate()
    timer = nil
    textLayer.removeFromSuperlayer()
  }

  var accessibilityText: String { shownTitle }

  private func draw(_ title: String) {
    guard let button else { return }
    var color = NSColor.labelColor.cgColor
    button.effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.labelColor.cgColor }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    textLayer.string = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
    CATransaction.commit()
  }

  private func sample() {
    guard let ticks = HostSampler.cpuTicks(), let pages = HostSampler.memoryPages() else { return }
    let cpu = previousTicks.map { CPUTicks.percentBusy(from: $0, to: ticks) } ?? 0
    previousTicks = ticks
    let memory = pages.percentUsed(totalBytes: HostSampler.physicalMemory)
    // Redraw only when the shown text changes.
    let title = String(format: "CPU %.0f%% MEM %.0f%%", cpu, memory)
    guard title != shownTitle else { return }
    shownTitle = title
    draw(title)
  }
}
