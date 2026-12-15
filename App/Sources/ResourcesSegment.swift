import AppKit
import CrabMonCore
import CrabMonSystem

/// CPU and memory at the trailing end of the Usage item, every 5 s (brief §5, UI and Sampling).
/// Each is the metric's symbol and a moving histogram of the last five minutes, one column per 30 s,
/// tinted amber from 80% and red from 95%; rings are kept for Claude usage, so the two kinds read
/// apart.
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
    let histogram = HistogramLayer()
    var history = LoadHistory()
    var percent: Int? { history.latest }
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
  private let histogramWidth = HistogramLayer.width
  private let histogramHeight: CGFloat = 14
  /// The gap before the segment and between the gauges: the Usage item's gap between accounts.
  private let gap = UsageStatusItem.gap

  /// The segment's fixed width.
  var width: CGFloat { 2 * (gap + iconSize + 3 + histogramWidth) }

  init(button: NSStatusBarButton) {
    self.button = button
    button.wantsLayer = true
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    for gauge in gauges {
      gauge.icon.contentsGravity = .resizeAspect
      gauge.icon.contentsScale = scale
      for layer in [gauge.icon, gauge.histogram.layer] { button.layer?.addSublayer(layer) }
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
      gauge.histogram.place(
        CGRect(
          x: x, y: ((bounds.height - histogramHeight) / 2).rounded(), width: histogramWidth,
          height: histogramHeight),
        flipped: button.isFlipped)
      x += histogramWidth
    }
    CATransaction.commit()
    redrawAll()
  }

  /// Stops sampling and takes the gauges out of the button.
  func remove() {
    timer?.invalidate()
    timer = nil
    for gauge in gauges {
      for layer in [gauge.icon, gauge.histogram.layer] { layer.removeFromSuperlayer() }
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
    let now = Date().timeIntervalSinceReferenceDate
    for (index, value) in [cpu, memory].enumerated() {
      let before = gauges[index].history
      gauges[index].history.add(Int(min(max(value, 0), 100).rounded()), at: now)
      // Redraw only what changed.
      if gauges[index].history != before { draw(index) }
    }
  }

  private func redrawAll() {
    for index in gauges.indices { draw(index) }
  }

  private func draw(_ index: Int) {
    guard let button else { return }
    let gauge = gauges[index]
    let columns = gauge.history.columns
    var colors: [Int: CGColor] = [:]
    var track = NSColor.labelColor.cgColor
    var icon: CGImage?
    button.effectiveAppearance.performAsCurrentDrawingAppearance {
      for percent in Set(columns.compactMap { $0 }) {
        colors[percent] = RingLayer.tint(Double(percent), base: .labelColor).cgColor
      }
      track = NSColor.labelColor.withAlphaComponent(0.22).cgColor
      // Full label strength, like the bars: a secondary gray vanishes on the transparent menu bar.
      let configuration = NSImage.SymbolConfiguration(pointSize: iconSize - 1, weight: .semibold)
        .applying(.init(paletteColors: [.labelColor]))
      icon = NSImage(systemSymbolName: gauge.symbol, accessibilityDescription: gauge.name)?
        .withSymbolConfiguration(configuration)?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gauge.icon.contents = icon
    gauge.histogram.set(columns: columns, color: { colors[$0] ?? track }, track: track)
    CATransaction.commit()
  }
}
