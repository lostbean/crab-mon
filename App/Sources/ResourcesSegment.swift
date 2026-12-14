import AppKit
import CrabMonCore
import CrabMonSystem

/// CPU and memory at the trailing end of the Usage item, every 5 s (brief §5, UI and Sampling).
/// Each reads like an account's figure: a mark where the account's dot sits, then the percentage,
/// in the same font, on the same line, tinted amber from 80% and red from 95%. The mark is the
/// metric's symbol and a small level bar.
///
/// Everything is drawn by layers: setting a status button's title costs ~30 ms of CPU per update
/// (measured), a layer change ~1 ms, which keeps the closed-state budget (brief §3). The segment's
/// width is fixed, so updates never relayout the menu bar.
@MainActor
final class ResourcesSegment {
  private struct Gauge {
    let symbol: String
    let name: String
    let icon = CALayer()
    let track = CALayer()
    let fill = CALayer()
    let text = CATextLayer()
    var percent: Int?
  }

  private weak var button: NSStatusBarButton?
  private let font = UsageStatusItem.font
  private var gauges = [
    Gauge(symbol: "cpu", name: "CPU"),
    Gauge(symbol: "memorychip", name: "memory"),
  ]
  private var previousTicks = HostSampler.cpuTicks()
  private var timer: Timer?
  private var appearanceObservation: NSKeyValueObservation?

  // Geometry, in points.
  private let iconSize: CGFloat = 13
  private let barSize = CGSize(width: 4, height: 11)
  /// Room for "88%": the gauges are spaced by two digits, so the gaps match the Usage title's; a
  /// rare "100%" runs into the gap after it.
  private let textSlot: CGFloat
  private let textWidth: CGFloat
  /// The gap before the segment and between the gauges: the Usage title's own gap between accounts.
  private let gap: CGFloat

  /// The segment's fixed width.
  let width: CGFloat

  init(button: NSStatusBarButton) {
    self.button = button
    textSlot = ceil(NSAttributedString(string: "88%", attributes: [.font: font]).size().width)
    textWidth = ceil(NSAttributedString(string: "100%", attributes: [.font: font]).size().width)
    gap = ceil(NSAttributedString(string: "  ", attributes: [.font: font]).size().width)
    let gaugeWidth = iconSize + 2 + barSize.width + 3 + textSlot
    width = gap + gaugeWidth + gap + gaugeWidth + (textWidth - textSlot)
    button.wantsLayer = true
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    for gauge in gauges {
      gauge.icon.contentsGravity = .resizeAspect
      gauge.icon.contentsScale = scale
      gauge.track.cornerRadius = 1.5
      gauge.track.masksToBounds = true
      gauge.track.addSublayer(gauge.fill)
      gauge.text.contentsScale = scale
      for layer in [gauge.icon, gauge.track, gauge.text] { button.layer?.addSublayer(layer) }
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

  /// Places the gauges in the trailing `width` points of the button, on the Usage title's line.
  func layout() {
    guard let button else { return }
    let bounds = button.bounds
    let lineHeight = UsageStatusItem.lineHeight
    let lineY = (bounds.height - lineHeight) / 2
    var x = bounds.maxX - width + gap
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for gauge in gauges {
      gauge.icon.frame = CGRect(x: x, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
      x += iconSize + 2
      gauge.track.frame = CGRect(
        x: x, y: (bounds.height - barSize.height) / 2, width: barSize.width, height: barSize.height)
      x += barSize.width + 3
      gauge.text.frame = CGRect(x: x, y: lineY, width: textWidth, height: lineHeight)
      x += textSlot + gap
    }
    CATransaction.commit()
    redrawAll()
  }

  /// Stops sampling and takes the gauges out of the button.
  func remove() {
    timer?.invalidate()
    timer = nil
    for gauge in gauges {
      for layer in [gauge.icon, gauge.track, gauge.text] { layer.removeFromSuperlayer() }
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

  /// The Usage item's colors: amber from 80%, red from 95%.
  private func color(_ percent: Int) -> NSColor {
    percent >= 95 ? .systemRed : percent >= 80 ? .systemOrange : .labelColor
  }

  private func draw(_ index: Int) {
    guard let button else { return }
    let gauge = gauges[index]
    let percent = gauge.percent ?? 0
    var fill = NSColor.labelColor.cgColor
    var track = NSColor.labelColor.cgColor
    var text = NSColor.labelColor.cgColor
    var icon: CGImage?
    button.effectiveAppearance.performAsCurrentDrawingAppearance {
      let tint = color(percent)
      fill = tint.cgColor
      track = NSColor.labelColor.withAlphaComponent(0.22).cgColor
      text = (gauge.percent == nil ? NSColor.secondaryLabelColor : tint).cgColor
      let configuration = NSImage.SymbolConfiguration(pointSize: iconSize - 2, weight: .regular)
        .applying(.init(paletteColors: [.secondaryLabelColor]))
      icon = NSImage(systemSymbolName: gauge.symbol, accessibilityDescription: gauge.name)?
        .withSymbolConfiguration(configuration)?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    let level = barSize.height * CGFloat(percent) / 100
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gauge.icon.contents = icon
    gauge.track.backgroundColor = track
    gauge.fill.backgroundColor = fill
    // A flipped button's layers count y downwards; the bar fills from the bottom either way.
    let y = button.isFlipped ? barSize.height - level : 0
    gauge.fill.frame = CGRect(x: 0, y: y, width: barSize.width, height: level)
    gauge.text.string = NSAttributedString(
      string: gauge.percent.map { "\($0)%" } ?? "–", attributes: [.font: font, .foregroundColor: text])
    CATransaction.commit()
  }
}
