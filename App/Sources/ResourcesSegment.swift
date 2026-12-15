import AppKit
import CrabMonCore
import CrabMonSystem

/// CPU and memory at the trailing end of the Usage item, every 5 s (brief §5, UI and Sampling).
/// Each is the metric's symbol and a thick vertical level bar, tinted amber from 80% and red from 95%; rings
/// are kept for Claude usage, so the two kinds read apart.
///
/// Everything is drawn by layers: setting a status button's title costs ~30 ms of CPU per update
/// (measured), a layer change ~1 ms, which keeps the closed-state budget (brief §3). The segment's
/// width is fixed, so updates never relayout the menu bar.
@MainActor
final class ResourcesSegment {
  @MainActor private struct Gauge {
    let symbol: String
    let name: String
    let icon = CALayer()
    let bar = BarLayer()
    var percent: Int?
  }

  private weak var button: NSStatusBarButton?
  private var gauges = [
    Gauge(symbol: "cpu", name: "CPU"),
    Gauge(symbol: "memorychip", name: "memory"),
  ]
  private var previousTicks = HostSampler.cpuTicks()
  private var timer: Timer?
  private var appearanceObservation: NSKeyValueObservation?

  // Geometry, in points.
  private let iconSize: CGFloat = 13
  private let barWidth: CGFloat = 6
  private let barHeight: CGFloat = 14
  /// The gap before the segment and between the gauges: the Usage item's gap between accounts.
  private let gap = UsageStatusItem.gap

  /// The segment's fixed width.
  var width: CGFloat { 2 * (gap + iconSize + 3 + barWidth) }

  init(button: NSStatusBarButton) {
    self.button = button
    button.wantsLayer = true
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    for gauge in gauges {
      gauge.icon.contentsGravity = .resizeAspect
      gauge.icon.contentsScale = scale
      for layer in [gauge.icon, gauge.bar.layer] { button.layer?.addSublayer(layer) }
    }
    appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
      MainActor.assumeIsolated { self?.redrawAll() }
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

  /// Places the gauges in the `width` points before the button's trailing pad, centered on its
  /// height.
  func layout() {
    guard let button else { return }
    let bounds = button.bounds
    var x = bounds.maxX - UsageStatusItem.trailingPad - width
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for gauge in gauges {
      x += gap
      gauge.icon.frame = CGRect(x: x, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
      x += iconSize + 3
      gauge.bar.place(
        CGRect(x: x, y: ((bounds.height - barHeight) / 2).rounded(), width: barWidth, height: barHeight),
        flipped: button.isFlipped)
      x += barWidth
    }
    CATransaction.commit()
    redrawAll()
  }

  /// Stops sampling and takes the gauges out of the button.
  func remove() {
    timer?.invalidate()
    timer = nil
    for gauge in gauges {
      for layer in [gauge.icon, gauge.bar.layer] { layer.removeFromSuperlayer() }
    }
  }

  var accessibilityText: String {
    gauges.compactMap { gauge in gauge.percent.map { "\(gauge.name) \($0)%" } }.joined(separator: ", ")
  }

  private func sample() {
    guard let ticks = HostSampler.cpuTicks(), let pages = HostSampler.memoryPages() else { return }
    let cpu = previousTicks.map { CPUTicks.percentBusy(from: $0, to: ticks) } ?? 0
    previousTicks = ticks
    let memory = pages.percentUsed(totalBytes: HostSampler.physicalMemory)
    for (index, value) in [cpu, memory].enumerated() {
      let percent = Int(min(max(value, 0), 100).rounded())
      // Redraw only what changed.
      guard gauges[index].percent != percent else { continue }
      gauges[index].percent = percent
      draw(index)
    }
  }

  private func redrawAll() {
    for index in gauges.indices { draw(index) }
  }

  private func draw(_ index: Int) {
    guard let button else { return }
    let gauge = gauges[index]
    var color = NSColor.labelColor.cgColor
    var track = color
    var icon: CGImage?
    button.effectiveAppearance.performAsCurrentDrawingAppearance {
      color = RingLayer.tint(Double(gauge.percent ?? 0), base: .labelColor).cgColor
      track = NSColor.labelColor.withAlphaComponent(0.22).cgColor
      let configuration = NSImage.SymbolConfiguration(pointSize: iconSize - 2, weight: .regular)
        .applying(.init(paletteColors: [.secondaryLabelColor]))
      icon = NSImage(systemSymbolName: gauge.symbol, accessibilityDescription: gauge.name)?
        .withSymbolConfiguration(configuration)?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gauge.icon.contents = icon
    gauge.bar.set(level: gauge.percent.map { Double($0) / 100 }, color: color, track: track)
    CATransaction.commit()
  }
}
