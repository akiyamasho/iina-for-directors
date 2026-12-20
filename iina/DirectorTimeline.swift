import Cocoa

/// A window-local filmstrip. Only the visible page is requested from the decoder.
/// The timeline follows playback in pages so nearby frames stay still while scrubbing.
final class DirectorTimeline: NSView {
  private weak var controller: MainWindowController?
  private let frames = DirectorFrames()
  private let waveform = DirectorWaveform()
  private var file: URL?
  private var duration = 0.0
  private var fps = 24.0
  private var position = 0.0
  private var start = 0.0
  private var span = 0.0
  private var page = [NSImage?]()
  private var peaks = [UInt8]()
  private var envelope: NSBezierPath?
  private var scanning = false
  private var dragTime: Double?
  private var wasPlaying = false
  private var requested = [Double]()
  private let preview = NSImageView()
  private let time = NSButton()
  private let gold = NSColor(srgbRed: 1, green: 0.75, blue: 0.19, alpha: 1)
  private let ivory = NSColor(srgbRed: 1, green: 0.96, blue: 0.86, alpha: 1)
  private var rail: CGFloat { max(1, bounds.width - 20) }
  private var count: Int { max(2, min(80, Int(rail / 76))) }
  private var frameSpan: Double { min(duration, Double(count) / fps) }
  private var atFrames: Bool { span <= frameSpan + 0.000001 }
  private var trackVisible: Bool { file != nil && bounds.width >= 310 && (superview?.bounds.height ?? 0) >= 280 }
  private var height: NSLayoutConstraint!
  private var buttons = [NSButton]()

  init(_ controller: MainWindowController, in content: NSView) {
    self.controller = controller
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(self)
    controller.sidebars.pinBetweenSidebars(self)
    height = heightAnchor.constraint(equalToConstant: 0)
    height.isActive = true
    bottomAnchor.constraint(equalTo: controller.oscBottomView.topAnchor).isActive = true
    preview.imageScaling = .scaleProportionallyUpOrDown
    preview.wantsLayer = true
    preview.layer?.backgroundColor = NSColor.black.cgColor
    preview.layer?.cornerRadius = 5
    preview.layer?.masksToBounds = true
    preview.isHidden = true
    content.addSubview(preview)
    appearance = NSAppearance(named: .darkAqua)
    time.target = self
    time.action = #selector(jump)
    time.toolTip = "Jump to time"
    time.isBordered = false
    time.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    addSubview(time)
    for (index, title) in ["−", "Fit", "+", "Frames"].enumerated() {
      let button = NSButton(title: title, target: self, action: #selector(zoom(_:)))
      button.tag = index
      button.bezelStyle = .rounded
      button.controlSize = .small
      button.toolTip = ["Zoom out", "Entire clip", "Zoom in", "One frame per cell"][index]
      addSubview(button)
      buttons.append(button)
    }
    toolTip = "Drag either track to scrub. Scroll to move through the clip."
  }

  required init?(coder: NSCoder) { nil }

  func reset() {
    frames.cancel()
    waveform.cancel()
    file = nil
    dragTime = nil
    requested = []
    page = []
    peaks = []
    envelope = nil
    preview.isHidden = true
    preview.image = nil
    height.constant = 0
    needsDisplay = true
  }

  func sync() {
    guard let info = controller?.player.info, info.state.loaded, let url = info.currentURL,
          url.isFileURL, !info.isNetworkResource, let total = info.videoDuration?.second,
          total.isFinite, total > 0, total < 1e9,
          let track = info.videoTracks.first(where: { !$0.isAlbumart }) else {
      if file != nil { reset() }
      return
    }
    if file != url {
      reset()
      file = url
      duration = total
      span = total
      start = 0
      fps = track.demuxFps.flatMap { (1...480).contains($0) ? $0 : nil } ?? 24
      scanning = true
      waveform.generate(path: url.path, duration: total) { [weak self] data in
        guard let self, self.file == url else { return }
        self.scanning = false
        self.peaks = Array(data)
        self.envelope = nil
        self.needsDisplay = true
      }
      resizeTrack()
    }
    guard dragTime == nil, let seconds = info.videoPosition?.second, seconds.isFinite else { return }
    position = min(duration, max(0, seconds))
    if position < start || (position >= start + span && start + span < duration) {
      movePage(to: position - span * 0.2)
    }
    displayPosition(position)
  }

  func resizeTrack() {
    let value: CGFloat = trackVisible ? 112 : 0
    if height.constant != value { height.constant = value }
  }

  override func layout() {
    super.layout()
    resizeTrack()
    guard trackVisible else { return }
    time.frame = NSRect(x: 6, y: 85, width: 107, height: 24)
    var x = bounds.maxX - 8
    for (button, width) in zip(buttons.reversed(), [66, 28, 38, 28]) {
      x -= CGFloat(width)
      button.frame = NSRect(x: x, y: 85, width: CGFloat(width), height: 24)
    }
    envelope = nil
    reload()
  }

  private func movePage(to value: Double) {
    start = min(max(0, duration - span), max(0, value))
    if atFrames { start = floor(start * fps) / fps }
    envelope = nil
    reload()
    needsDisplay = true
  }

  private func reload() {
    guard let file, span > 0, trackVisible else { return }
    let cells = min(count, max(1, Int(ceil(span * fps - 0.000001))))
    let targets = (0..<cells).map { index -> Double in
      let offset = atFrames ? Double(index) / fps : Double(index) * span / Double(cells)
      return min(duration, start + offset)
    }
    guard targets != requested else { return }
    requested = targets
    page = Array(repeating: nil, count: cells)
    frames.generate(path: file.path, times: targets.map { NSNumber(value: $0) }) { [weak self] index, image in
      guard let self, self.page.indices.contains(index), self.requested == targets else { return }
      self.page[index] = image
      self.needsDisplay = true
    }
    needsDisplay = true
  }

  @objc private func jump() { controller?.menuActionHandler.menuJumpTo(.dummy) }

  @objc private func zoom(_ sender: NSButton) {
    guard file != nil else { return }
    switch sender.tag {
    case 0: span = min(duration, span * 2)
    case 1: span = duration
    case 2: span = max(frameSpan, span / 2)
    default: span = frameSpan
    }
    movePage(to: position - span / 2)
  }

  private func displayPosition(_ seconds: Double) {
    let label = VideoTime(seconds).stringRepresentationWithPrecision(3)
    if time.title != label { time.title = label }
    needsDisplay = true
  }

  override var mouseDownCanMoveWindow: Bool { false }
  override func mouseDown(with event: NSEvent) {
    guard let player = controller?.player, file != nil, player.info.state.loaded else { return }
    wasPlaying = player.info.state == .playing
    if wasPlaying { player.pause() }
    scrub(event, final: false)
  }
  override func mouseDragged(with event: NSEvent) {
    if dragTime != nil { scrub(event, final: false) }
  }
  override func mouseUp(with event: NSEvent) {
    if dragTime != nil { scrub(event, final: true) }
  }
  private func scrub(_ event: NSEvent, final: Bool) {
    guard let player = controller?.player, file == player.info.currentURL, let parent = superview else { reset(); return }
    let fraction = min(1, max(0, (convert(event.locationInWindow, from: nil).x - 10) / rail))
    let index = min(page.count - 1, Int(fraction * Double(page.count)))
    var target = start + fraction * span
    if atFrames, requested.indices.contains(index) { target = requested[index] }
    target = min(target, max(0, duration - 0.001))
    dragTime = final ? nil : target
    position = target
    displayPosition(target)
    preview.isHidden = true
    if !final, page.indices.contains(index) {
      let nearby = player.info.getThumbnail(forSecond: target)
      let overview = nearby.flatMap { abs($0.realTime - target) < span / Double(page.count) ? $0.image : nil }
      if let image = atFrames ? page[index] : (overview ?? page[index]) {
        preview.image = image
        let x = min(bounds.width - 188, max(8, fraction * rail + 10 - 90))
        preview.frame = convert(NSRect(x: x, y: bounds.height + 6, width: 180, height: 102), to: parent)
        preview.isHidden = false
      }
    }
    player.scrub(to: target, final: final, precise: atFrames)
    if final, wasPlaying { player.resume() }
  }

  override func scrollWheel(with event: NSEvent) {
    guard dragTime == nil, span < duration else { return }
    let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
    guard delta != 0 else { return }
    let shift = max(1 / fps, abs(delta) * span / (event.hasPreciseScrollingDeltas ? rail : 12))
    let next = min(duration, max(0, position - (delta < 0 ? -shift : shift)))
    movePage(to: next - span / 2)
    position = next
    displayPosition(next)
    controller?.player.scrub(to: next, final: true)
  }

  private func waveformPath() -> NSBezierPath {
    if let envelope { return envelope }
    let path = NSBezierPath()
    let scale = Double(peaks.count) / duration
    let columns = Int(rail)
    for column in 0..<columns {
      let lo = min(peaks.count - 1, Int((start + span * Double(column) / rail) * scale))
      let hi = min(peaks.count, max(lo + 1, Int((start + span * Double(column + 1) / rail) * scale)))
      let amplitude = max(0.5, sqrt(Double(peaks[lo..<hi].max() ?? 0) / 255) * 13)
      let x = 10.5 + Double(column)
      path.move(to: NSPoint(x: x, y: 19 - amplitude))
      path.line(to: NSPoint(x: x, y: 19 + amplitude))
    }
    envelope = path
    return path
  }

  override func draw(_ dirtyRect: NSRect) {
    guard trackVisible, span > 0 else { return }
    NSColor(srgbRed: 0.105, green: 0.065, blue: 0.105, alpha: 0.96).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                                                     .foregroundColor: ivory.withAlphaComponent(0.82)]
    if bounds.width > 410 {
      let label = atFrames ? String(format: "%.3g fps", fps) : VideoTime(span).stringRepresentationWithPrecision(span < 10 ? 3 : 0) + " visible"
      label.draw(at: NSPoint(x: 119, y: 91), withAttributes: attributes)
    }
    let width = rail / Double(max(page.count, 1))
    for (index, image) in page.enumerated() {
      let x = 10 + Double(index) * width
      let rect = NSRect(x: x, y: 37, width: width - 1, height: 43)
      NSColor.white.withAlphaComponent(0.075).setFill()
      rect.fill()
      if let image, image.size.width > 0, image.size.height > 0 {
        let factor = max(rect.width / image.size.width, rect.height / image.size.height)
        let crop = NSRect(x: (image.size.width - rect.width / factor) / 2, y: (image.size.height - rect.height / factor) / 2,
                          width: rect.width / factor, height: rect.height / factor)
        image.draw(in: rect, from: crop, operation: .sourceOver, fraction: 1)
      }
      ivory.withAlphaComponent(0.6).setFill()
      NSRect(x: x, y: 80, width: 1, height: 4).fill()
      if atFrames {
        let label = "#\(Int((requested[index] * fps).rounded()))"
        NSColor.black.withAlphaComponent(0.65).setFill()
        NSRect(x: x, y: 37, width: min(width, label.size(withAttributes: attributes).width + 8), height: 15).fill()
        label.draw(at: NSPoint(x: x + 4, y: 38), withAttributes: attributes)
      }
    }
    if peaks.isEmpty {
      (scanning ? "Reading audio…" : "No audio preview").draw(at: NSPoint(x: 12, y: 12), withAttributes: attributes)
    } else {
      NSColor(srgbRed: 0.97, green: 0.43, blue: 0.36, alpha: 1).setStroke()
      waveformPath().stroke()
    }
    let x = 10 + rail * min(1, max(0, ((dragTime ?? position) - start) / span))
    gold.setFill()
    NSRect(x: x - 1, y: 3, width: 2, height: 78).fill()
    let cap = NSBezierPath()
    cap.move(to: NSPoint(x: x - 5, y: 85))
    cap.line(to: NSPoint(x: x + 5, y: 85))
    cap.line(to: NSPoint(x: x, y: 78))
    cap.fill()
  }
}
