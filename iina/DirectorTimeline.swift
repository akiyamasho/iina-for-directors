import Cocoa

/// A window-local filmstrip. Only the visible page is requested from the decoder.
/// The timeline follows playback in pages so nearby frames stay still while scrubbing.
final class DirectorTimeline: NSView {
  private weak var controller: MainWindowController?
  private let frames = DirectorFrames()
  private let peek = DirectorFrames()
  private var frameTimes = [Double]()
  private var pendingTimes: [Double]?
  private var fineAnchor: (x: CGFloat, index: Int)?
  private var wheelEnd: DispatchWorkItem?
  private var wheelRemainder = 0.0
  private var frameMode = false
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
  private var atFrames: Bool { frameMode || (frameTimes.isEmpty ? duration <= frameSpan : frameTimes.count <= count) }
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
    toolTip = "Drag to scrub. Hold Shift for one frame per 4 points. Scroll to step through frames."
  }

  required init?(coder: NSCoder) { nil }

  func reset() {
    frames.cancel()
    peek.cancel()
    wheelEnd?.cancel()
    wheelEnd = nil
    frameTimes = []
    pendingTimes = nil
    frameMode = false
    fineAnchor = nil
    wheelRemainder = 0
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
      waveform.generate(path: url.path, duration: total, frameTimes: { [weak self] data in
        guard let self, self.file == url, !data.isEmpty else { return }
        let times = data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
        if self.dragTime != nil { self.pendingTimes = times } else { self.installIndex(times) }
      }) { [weak self] data in
        guard let self, self.file == url else { return }
        self.scanning = false
        self.peaks = Array(data)
        self.envelope = nil
        self.needsDisplay = true
      }
      resizeTrack()
    }
    guard dragTime == nil, wheelEnd == nil, let seconds = info.videoPosition?.second, seconds.isFinite else { return }
    position = min(duration, max(0, seconds))
    if position < start || (position >= start + span && start + span < duration) {
      movePage(to: position - span * 0.2)
    }
    displayPosition(position)
  }

  private func installIndex(_ times: [Double]) {
    pendingTimes = nil
    frameTimes = times
    movePage(to: start)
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

    envelope = nil
    reload()
    needsDisplay = true
  }

  private func reload() {
    guard let file, span > 0, trackVisible else { return }
    let targets: [Double]
    if atFrames {
      let last = frameNumber(duration)
      let cursor = frameNumber(position)
      var first = min(frameNumber(start), max(0, last - count + 1))
      if cursor < first || cursor >= first + count {
        first = min(max(0, cursor - count / 2), max(0, last - count + 1))
      }
      let end = min(first + count, last + 1)
      targets = (first..<end).map { frameTime($0) }
      start = frameTime(first)
      span = max(0.000001, (end > last ? duration : frameTime(end)) - start)
    } else {
      targets = (0..<count).map { frameTime(frameNumber(start + Double($0) * span / Double(count))) }
    }
    guard targets != requested else { return }
    requested = targets
    page = Array(repeating: nil, count: targets.count)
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
    frameMode = sender.tag == 3 || (sender.tag == 2 && span <= frameSpan + 0.000001)
    movePage(to: position - span / 2)
  }

  private func displayPosition(_ seconds: Double) {
    let label = VideoTime(seconds).stringRepresentationWithPrecision(3)
    if time.title != label { time.title = label }
    needsDisplay = true
  }

  override var mouseDownCanMoveWindow: Bool { false }

  private func frameNumber(_ seconds: Double) -> Int {
    guard !frameTimes.isEmpty else {
      return min(max(0, Int(ceil(duration * fps)) - 1), max(0, Int(floor(seconds * fps + 0.000001))))
    }
    // Last presentation timestamp at or before the pointer. Use the same
    // ordering for retimed footage, reverse movement and the numbered strip.
    var low = 0, high = frameTimes.count
    while low < high {
      let mid = low + (high - low) / 2
      if frameTimes[mid] <= seconds + 0.000001 { low = mid + 1 } else { high = mid }
    }
    return max(0, low - 1)
  }

  private func frameTime(_ index: Int) -> Double {
    if frameTimes.isEmpty { return Double(min(max(0, index), frameNumber(duration))) / fps }
    return frameTimes[min(frameTimes.count - 1, max(0, index))]
  }

  override func mouseDown(with event: NSEvent) {
    guard let player = controller?.player, file != nil, player.info.state.loaded else { return }
    wheelEnd?.cancel()
    wheelEnd = nil
    wasPlaying = player.info.state == .playing
    if wasPlaying { player.pause() }
    fineAnchor = nil
    scrub(event, final: false)
  }

  override func mouseDragged(with event: NSEvent) {
    if dragTime != nil { scrub(event, final: false) }
  }

  override func mouseUp(with event: NSEvent) {
    if dragTime != nil { scrub(event, final: true) }
  }

  private func scrub(_ event: NSEvent, final: Bool) {
    guard let player = controller?.player, let file, file == player.info.currentURL,
          let parent = superview, player.info.state.loaded else { reset(); return }
    let point = convert(event.locationInWindow, from: nil).x
    let fraction = min(1, max(0, (point - 10) / rail))
    let cell = min(page.count - 1, Int(fraction * Double(page.count)))
    var target = atFrames && requested.indices.contains(cell) ? requested[cell]
      : frameTime(frameNumber(start + fraction * span))

    // Shift can be pressed during a normal drag. Keep the fine anchor through
    // release so lifting the modifier first doesn't jump to an unrelated time.
    if event.modifierFlags.contains(.shift) || (final && fineAnchor != nil) {
      if fineAnchor == nil {
        let nearHead = abs(point - playheadX(position)) < 6
        fineAnchor = (point, frameNumber(dragTime ?? (nearHead ? position : target)))
      }
      if let anchor = fineAnchor {
        target = frameTime(anchor.index + Int(((point - anchor.x) / 4).rounded(.towardZero)))
      }
    } else {
      fineAnchor = nil
    }
    guard final || target != dragTime else { return }
    dragTime = final ? nil : target
    position = target
    if target < start || target >= start + span { movePage(to: target - span / 2) }
    displayPosition(target)
    player.scrub(to: target, final: final)
    if final {
      fineAnchor = nil
      peek.cancel()
      preview.image = nil
      preview.isHidden = true
      if wasPlaying { player.resume() }
      if let pending = pendingTimes { installIndex(pending) }
      return
    }

    let x = min(bounds.width - 188, max(8, playheadX(target) - 90))
    preview.frame = convert(NSRect(x: x, y: bounds.height + 6, width: 180, height: 102), to: parent)
    // Never advertise a nearby keyframe as the currently selected picture.
    if let index = requested.firstIndex(of: target), let image = page[index] {
      preview.image = image
      preview.isHidden = false
    } else {
      preview.isHidden = true
      peek.generate(path: file.path, times: [NSNumber(value: target)]) { [weak self] _, image in
        guard let self, self.file == file, self.dragTime == target else { return }
        self.preview.image = image
        self.preview.isHidden = false
      }
    }
  }

  override func scrollWheel(with event: NSEvent) {
    guard dragTime == nil, file != nil, event.momentumPhase.isEmpty else { return }
    let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
    if event.phase.contains(.began) { wheelRemainder = 0 }
    guard delta.isFinite, delta != 0 else { return }
    // A wheel notch is a frame. Integrate high-resolution trackpad deltas
    // instead of turning every tiny input sample into a full frame.
    wheelRemainder -= event.hasPreciseScrollingDeltas ? delta / 4 : (delta > 0 ? 1 : -1)
    let step = Int(min(500, max(-500, wheelRemainder.rounded(.towardZero))))
    guard step != 0 else { return }
    wheelRemainder -= Double(step)
    let next = frameTime(frameNumber(position) + step)
    guard next != position else { return }
    position = next
    if next < start || next >= start + span { movePage(to: next - span / 2) }
    displayPosition(next)
    wheelEnd?.cancel()
    controller?.player.scrub(to: next, final: false)
    let end = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.wheelEnd = nil
      guard let player = self.controller?.player, self.file == player.info.currentURL, player.isScrubbing else { return }
      player.scrub(to: next, final: true)
    }
    wheelEnd = end
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: end)
  }

  private func playheadX(_ shown: Double) -> CGFloat {
    let ratio: Double
    if atFrames, let first = requested.first {
      ratio = (Double(frameNumber(shown) - frameNumber(first)) + 0.5) / Double(requested.count)
    } else {
      ratio = (shown - start) / span
    }
    return 10 + rail * min(1, max(0, ratio))
  }

  // In Frames mode the cells have equal widths, even for unequal frame
  // durations. Map the waveform through those same cell boundaries.
  private func timeAtColumn(_ column: Int) -> Double {
    let fraction = min(1, Double(column) / rail)
    guard atFrames, !requested.isEmpty else { return start + span * fraction }
    let slot = fraction * Double(requested.count)
    let index = min(requested.count - 1, Int(slot))
    let end = index + 1 < requested.count ? requested[index + 1] : start + span
    return requested[index] + (end - requested[index]) * (slot - Double(index))
  }

  private func waveformPath() -> NSBezierPath {
    if let envelope { return envelope }
    let path = NSBezierPath()
    let scale = Double(peaks.count) / duration
    let columns = Int(rail)
    for column in 0..<columns {
      let lo = min(peaks.count - 1, Int(timeAtColumn(column) * scale))
      let hi = min(peaks.count, max(lo + 1, Int(timeAtColumn(column + 1) * scale)))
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
      if let dragTime {
        var highlight = attributes
        highlight[.foregroundColor] = gold
        "#\(frameNumber(dragTime))".draw(at: NSPoint(x: 119, y: 91), withAttributes: highlight)
      } else {
        label.draw(at: NSPoint(x: 119, y: 91), withAttributes: attributes)
      }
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
        let label = "#\(frameNumber(requested[index]))"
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
    let x = playheadX(dragTime ?? position)
    gold.setFill()
    NSRect(x: x - 1, y: 3, width: 2, height: 78).fill()
    let cap = NSBezierPath()
    cap.move(to: NSPoint(x: x - 5, y: 85))
    cap.line(to: NSPoint(x: x + 5, y: 85))
    cap.line(to: NSPoint(x: x, y: 78))
    cap.fill()
  }
}
