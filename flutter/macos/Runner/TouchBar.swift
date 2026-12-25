// The Touch Bar: browsing controls, and playback controls while Now Playing is
// open or the window is in Compact mode, where the down chevron opens the full window. The middle is one view of our own rather than two bars the system
// swaps, so the switch moves like the app does: the back arrow turns into
// Now Playing's down chevron, Search gives way to Lyrics and Like, the
// playback buttons slide over and the song shrinks into the scrubber.
//
// lib/platform/touch_bar.dart sends what to show over the cascade/touchbar
// channel and runs the taps through the same actions as the app's buttons.
// Views only: layers added straight onto a button never reach the Touch Bar.
import Cocoa
import FlutterMacOS

private let ease = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1) // Now Playing's slide
private let slideSeconds = 0.38

private func symbol(_ name: String, label: String) -> NSImage {
  let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
  return NSImage(systemSymbolName: name, accessibilityDescription: label)!.withSymbolConfiguration(config)!
}

private func button(_ name: String, _ label: String, _ target: AnyObject, _ action: Selector) -> NSButton {
  let b = NSButton(image: symbol(name, label: label), target: target, action: action)
  b.setAccessibilityLabel(label)
  return b
}

/// The Mac's own volume icon for a level, in its stages: muted, then one, two or three waves.
private func volumeSymbol(_ v: Double) -> String {
  v <= 0 ? "speaker.slash.fill" : v < 1.0 / 3 ? "speaker.wave.1.fill" : v < 2.0 / 3 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
}

private func time(_ seconds: Double) -> String {
  let s = max(0, Int(seconds.rounded(.down)))
  return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// What Dart sent (touchBarState in touch_bar.dart).
private struct State {
  var songId = "", title = "", artist = "", image: String?, file: String?, headers: [String: String] = [:]
  var back = false // the last song change went back (SkipDirection in queue.dart)
  var hasSong = false, playing = false, liked = false, nowPlaying = false, lyrics = false, compact = false, canBack = false, calm = false
  var position = 0.0, length = 0.0, volume = 0.7
  var accent = NSColor.systemPink

  init() {}
  init(_ m: [String: Any]) {
    songId = m["songId"] as? String ?? ""
    back = m["back"] as? Bool ?? false
    title = m["title"] as? String ?? ""
    artist = m["artist"] as? String ?? ""
    image = m["image"] as? String
    file = m["file"] as? String
    headers = m["headers"] as? [String: String] ?? [:]
    hasSong = m["hasSong"] as? Bool ?? false
    playing = m["playing"] as? Bool ?? false
    liked = m["liked"] as? Bool ?? false
    nowPlaying = m["nowPlaying"] as? Bool ?? false
    lyrics = m["lyrics"] as? Bool ?? false
    compact = m["compact"] as? Bool ?? false
    canBack = m["canBack"] as? Bool ?? false
    calm = m["calm"] as? Bool ?? false
    position = (m["position"] as? NSNumber)?.doubleValue ?? 0
    length = (m["length"] as? NSNumber)?.doubleValue ?? 0
    volume = (m["volume"] as? NSNumber)?.doubleValue ?? 0.7
    if let argb = (m["accent"] as? NSNumber)?.uint32Value {
      accent = NSColor(
        srgbRed: CGFloat(argb >> 16 & 0xFF) / 255, green: CGFloat(argb >> 8 & 0xFF) / 255,
        blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    }
  }
}

extension NSTouchBarItem.Identifier {
  fileprivate static let cascadeBack = Self("xyz.chaosinc.cascade.back")
  fileprivate static let cascadeMiddle = Self("xyz.chaosinc.cascade.middle")
  fileprivate static let cascadeVolume = Self("xyz.chaosinc.cascade.volume")
  fileprivate static let cascadeVolumeTrack = Self("xyz.chaosinc.cascade.volume.track")
}

final class CascadeTouchBar: NSObject, NSTouchBarDelegate {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var state = State()
  private var back: ChevronButton?
  private var middle: MiddleView?
  private var volumeTracks: [TrackView] = []
  private weak var volumeItem: NSPopoverTouchBarItem?
  private var volumeShown: String?
  private var coverFor: String?

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    channel = FlutterMethodChannel(name: "cascade/touchbar", binaryMessenger: messenger)
    self.window = window
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "state":
        self?.show(State(call.arguments as? [String: Any] ?? [:]))
        result(nil)
      case "clear":
        self?.window?.touchBar = nil
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func send(_ method: String, _ value: Any) {
    channel.invokeMethod(method, arguments: value)
  }

  private func show(_ next: State) {
    let was = state
    state = next
    guard let window else { return }
    if window.touchBar == nil {
      let bar = NSTouchBar()
      bar.delegate = self
      bar.defaultItemIdentifiers = [.cascadeBack, .cascadeMiddle, .cascadeVolume]
      window.touchBar = bar // its items are made with this state, already in place
      return
    }
    let seconds = next.calm || was.nowPlaying == next.nowPlaying ? 0 : slideSeconds
    back?.update(next, duration: seconds)
    middle?.update(next, duration: seconds)
    for t in volumeTracks where !t.isDragging { t.value = next.volume }
    showVolume(next.volume)
    if was.songId != next.songId { coverFor = nil } // the incoming card needs its cover, even from the same album
    loadCover()
  }

  /// The song's cover for the chip: a downloaded file, or the server's image with its headers.
  private func loadCover() {
    let key = state.file ?? state.image
    guard key != coverFor else { return }
    coverFor = key
    middle?.setCover(nil)
    if let file = state.file {
      middle?.setCover(NSImage(contentsOfFile: file))
    } else if let image = state.image, let url = URL(string: image) {
      var request = URLRequest(url: url)
      for (k, v) in state.headers { request.setValue(v, forHTTPHeaderField: k) }
      URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
        let picture = data.flatMap(NSImage.init(data:))
        DispatchQueue.main.async {
          guard let self, self.coverFor == key else { return }
          self.middle?.setCover(picture)
        }
      }.resume()
    }
  }

  func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
    switch id {
    case .cascadeBack:
      let b = ChevronButton(target: self, action: #selector(tapBack))
      b.update(state, duration: 0)
      back = b
      let item = NSCustomTouchBarItem(identifier: id)
      item.view = b
      return item
    case .cascadeMiddle:
      let m = MiddleView(owner: self)
      m.update(state, duration: 0)
      middle = m
      coverFor = nil
      loadCover()
      let item = NSCustomTouchBarItem(identifier: id)
      item.view = m
      return item
    case .cascadeVolume:
      // A tap opens the slider; press and slide changes it without opening, as the system's volume
      // does, with the same speaker that shows the level in stages.
      let item = NSPopoverTouchBarItem(identifier: id)
      item.customizationLabel = "Volume"
      volumeItem = item
      volumeShown = nil
      showVolume(state.volume)
      volumeTracks = []
      item.popoverTouchBar = volumeBar()
      item.pressAndHoldTouchBar = volumeBar()
      return item
    default:
      return nil
    }
  }

  /// The same track as the song's scrubber: the knob jumps to the finger and the volume follows it.
  private func volumeBar() -> NSTouchBar {
    let t = TrackView(sample: "100%")
    t.label = { "\(Int(($0 * 100).rounded()))%" }
    t.setAccessibilityLabel("Volume")
    t.value = state.volume
    t.onChange = { [weak self, weak t] v in
      guard let self, let t else { return }
      self.volumeChanged(v, from: t)
    }
    t.widthAnchor.constraint(equalToConstant: 520).isActive = true
    volumeTracks.append(t)
    let item = NSCustomTouchBarItem(identifier: .cascadeVolumeTrack)
    item.view = t
    let bar = NSTouchBar()
    bar.templateItems = [item]
    bar.defaultItemIdentifiers = [item.identifier]
    return bar
  }

  @objc fileprivate func tapBack() { send("tap", "back") }
  @objc fileprivate func tapSearch() { send("tap", "search") }
  @objc fileprivate func tapPrev() { send("tap", "prev") }
  @objc fileprivate func tapPlay() { send("tap", "playPause") }
  @objc fileprivate func tapNext() { send("tap", "next") }
  @objc fileprivate func tapSong() { send("tap", "open") }
  @objc fileprivate func tapLyrics() { send("tap", "lyrics") }
  @objc fileprivate func tapLike() { send("tap", "like") }
  fileprivate func seek(_ seconds: Double) { send("seek", seconds) }

  private func volumeChanged(_ v: Double, from sender: TrackView) {
    for t in volumeTracks where t !== sender { t.value = v }
    showVolume(v)
    send("volume", v)
  }

  private func showVolume(_ v: Double) {
    guard let item = volumeItem else { return }
    let name = volumeSymbol(v)
    guard name != volumeShown else { return }
    volumeShown = name
    let image = symbol(name, label: "Volume")
    item.collapsedRepresentationImage = image
    (item.collapsedRepresentation as? NSButton)?.image = image
    item.collapsedRepresentation.setAccessibilityLabel("Volume, \(Int((v * 100).rounded())) percent")
  }
}

/// Back while browsing, a down chevron in Now Playing: the same arrow, a quarter turn apart.
private final class ChevronButton: NSButton {
  private let arrow = NSImageView(frame: NSRect(x: 19, y: 4, width: 22, height: 22))

  convenience init(target: AnyObject, action: Selector) {
    self.init(title: "", target: target, action: action)
    arrow.image = symbol("chevron.left", label: "Back")
    arrow.contentTintColor = .white
    addSubview(arrow)
    widthAnchor.constraint(equalToConstant: 60).isActive = true
    heightAnchor.constraint(equalToConstant: 30).isActive = true
  }

  func update(_ s: State, duration: Double) {
    isEnabled = s.nowPlaying || s.canBack
    arrow.alphaValue = isEnabled ? 1 : 0.35
    setAccessibilityLabel(s.compact ? "Open the full window" : s.nowPlaying ? "Close Now Playing" : "Back")
    let angle: CGFloat = s.nowPlaying ? -90 : 0 // clockwise: "<" becomes "v"
    guard arrow.frameCenterRotation != angle else { return }
    if duration == 0 {
      arrow.frameCenterRotation = angle
      return
    }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = duration
      ctx.timingFunction = ease
      ctx.allowsImplicitAnimation = true
      arrow.animator().frameCenterRotation = angle
    }
  }
}

/// A track with a knob and a label, dragged with a finger: the song's place
/// and the volume. The knob jumps to the finger and it reports as the finger
/// moves (as the app's own seek bar does) and once more where it lifts.
private final class TrackView: NSView {
  var label: (Double) -> String = { _ in "" }
  var onChange: ((Double) -> Void)?
  var enabled = true
  var value = 0.0 {
    didSet {
      setAccessibilityValue(label(value))
      needsDisplay = true
    }
  }
  var isDragging: Bool { dragging != nil }
  private var dragging: Double? // 0 to 1, under the finger
  private var reported: Double?
  private let labelWidth: CGFloat

  // The label rolls its changed characters as the app's RollingText does: up
  // and out going up, down going down, matched from the right, for 0.26 s.
  private var shown = ""
  private var old = ""
  private var rollStart = 0.0
  private var rollUp = true
  private var rollTimer: Timer?
  private static let rollTime = 0.26

  private static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)

  /// [sample] is the widest label it will show, so the track does not jump as the text changes.
  init(sample: String) {
    labelWidth = (sample as NSString).size(withAttributes: [.font: Self.font]).width
    super.init(frame: .zero)
    allowedTouchTypes = .direct
    setAccessibilityRole(.slider)
  }
  required init?(coder: NSCoder) { fatalError() }

  private var track: NSRect { NSRect(x: 8, y: bounds.midY - 2, width: bounds.width - labelWidth - 26, height: 4) }

  private func fraction(at touch: NSTouch) -> Double {
    min(1, max(0, (touch.location(in: self).x - track.minX) / track.width))
  }

  private func report(_ f: Double) {
    if let r = reported, abs(r - f) < 0.001 { return }
    reported = f
    onChange?(f)
  }

  override func touchesBegan(with event: NSEvent) {
    guard enabled, let t = event.touches(matching: .began, in: self).first else { return }
    reported = nil
    dragging = fraction(at: t)
    report(dragging!)
    needsDisplay = true
  }

  override func touchesMoved(with event: NSEvent) {
    guard dragging != nil, let t = event.touches(matching: .moved, in: self).first else { return }
    dragging = fraction(at: t)
    report(dragging!)
    needsDisplay = true
  }

  override func touchesEnded(with event: NSEvent) {
    guard let to = dragging else { return }
    dragging = nil
    report(to)
    value = to
  }

  override func touchesCancelled(with event: NSEvent) {
    dragging = nil
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let at = dragging ?? value
    let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.white]
    let text = label(at) as NSString
    let r = track
    NSColor(white: 1, alpha: 0.25).setFill()
    NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
    var done = r
    done.size.width *= min(1, max(0, at))
    NSColor.white.setFill()
    NSBezierPath(roundedRect: done, xRadius: 2, yRadius: 2).fill()
    let knob: CGFloat = dragging == nil ? 12 : 16
    NSBezierPath(ovalIn: NSRect(x: done.maxX - knob / 2, y: bounds.midY - knob / 2, width: knob, height: knob)).fill()
    drawRolling(text as String, at: NSPoint(x: r.maxX + 12, y: bounds.midY), attrs: attrs)
  }

  private func drawRolling(_ text: String, at origin: NSPoint, attrs: [NSAttributedString.Key: Any]) {
    let now = CACurrentMediaTime()
    if text != shown {
      let digits = { (t: String) in Int(t.filter(\.isNumber)) }
      if let a = digits(shown), let b = digits(text), a != b { rollUp = b > a }
      old = shown.isEmpty || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? text : shown
      shown = text
      rollStart = now
      if old != text && rollTimer == nil {
        rollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
          guard let self else { return t.invalidate() }
          self.needsDisplay = true
          if CACurrentMediaTime() - self.rollStart > Self.rollTime {
            t.invalidate()
            self.rollTimer = nil
          }
        }
      }
    }
    let lin = min(1, (now - rollStart) / Self.rollTime)
    let p = 1 - pow(1 - lin, 3) // ease out
    let new = Array(text), was = Array(old)
    let h = (text as NSString).size(withAttributes: attrs).height
    let box = NSRect(x: origin.x, y: origin.y - h / 2, width: labelWidth + 4, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: box).addClip()
    // Characters laid out left to right as the whole string would be; each
    // place's old character draws in the same slot, counted from the right.
    var x = origin.x
    for (i, ch) in new.enumerated() {
      let s = String(ch) as NSString
      let w = s.size(withAttributes: attrs).width
      let j = was.count - (new.count - i)
      let prev: Character? = j >= 0 && j < was.count ? was[j] : nil
      if p >= 1 || prev == ch {
        s.draw(at: NSPoint(x: x, y: box.minY), withAttributes: attrs)
      } else {
        let dir: CGFloat = rollUp ? 1 : -1 // Touch Bar y grows upward
        if let prev {
          var a = attrs
          a[.foregroundColor] = NSColor.white.withAlphaComponent(1 - p)
          (String(prev) as NSString).draw(at: NSPoint(x: x, y: box.minY + dir * p * h * 0.7), withAttributes: a)
        }
        var a = attrs
        a[.foregroundColor] = NSColor.white.withAlphaComponent(p)
        s.draw(at: NSPoint(x: x, y: box.minY - dir * (1 - p) * h * 0.7), withAttributes: a)
      }
      x += w
    }
    NSGraphicsContext.restoreGraphicsState()
  }
}

/// Browsing [search][|< >|| >|][cover, song] and Now Playing
/// [lyrics][like][|< >|| >|][scrubber], one view that moves between them.
private final class MiddleView: NSView {
  static let width: CGFloat = 470
  let search, lyrics, like, prev, play, next: NSButton
  let scrub = TrackView(sample: "88:88")
  private var length = 0.0
  private var nowPlaying: Bool?

  /// The song is two cards in a clipped box: on a song change the new one
  /// slides in from the side the skip went to (from the right going forward)
  /// and pushes the old one out the other side. A swipe drags the card and
  /// skips (left) or goes back (right), so that slide carries it on out.
  let songBox = SwipeBox()
  private var song: NSButton
  private var spare: NSButton
  private var songId: String?
  private var calm = false
  private static let placeholder = symbol("music.note", label: "")

  init(owner: CascadeTouchBar) {
    search = button("magnifyingglass", "Search", owner, #selector(CascadeTouchBar.tapSearch))
    lyrics = button("quote.bubble", "Lyrics", owner, #selector(CascadeTouchBar.tapLyrics))
    like = button("heart", "Like", owner, #selector(CascadeTouchBar.tapLike))
    prev = button("backward.fill", "Previous", owner, #selector(CascadeTouchBar.tapPrev))
    play = button("play.fill", "Play", owner, #selector(CascadeTouchBar.tapPlay))
    next = button("forward.fill", "Next", owner, #selector(CascadeTouchBar.tapNext))
    func card() -> NSButton {
      let b = NSButton(title: "", image: MiddleView.placeholder, target: owner, action: #selector(CascadeTouchBar.tapSong))
      b.imagePosition = .imageLeading
      b.cell?.lineBreakMode = .byTruncatingTail
      b.autoresizingMask = [.width, .height]
      return b
    }
    song = card()
    spare = card()
    super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 30))
    songBox.wantsLayer = true
    songBox.onMove = { [weak self] dx in self?.drag(dx) }
    songBox.onEnd = { [weak self, weak owner] dx in
      guard let self else { return }
      self.song.highlight(false)
      guard let dx, abs(dx) >= SwipeBox.swipe else {
        if let dx, abs(dx) < SwipeBox.tap { owner?.tapSong() }
        return self.settle()
      }
      if dx < 0 { owner?.tapNext() } else { owner?.tapPrev() }
      // No song change came (the end of the queue, or back restarting the song): put the card back.
      let card = self.song
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        if let self, card === self.song { self.settle() }
      }
    }
    songBox.layer?.masksToBounds = true
    songBox.addSubview(song)
    songBox.addSubview(spare)
    spare.isHidden = true
    scrub.setAccessibilityLabel("Song position")
    scrub.label = { [weak self] in time($0 * (self?.length ?? 0)) }
    scrub.onChange = { [weak self, weak owner] f in
      guard let self, self.length > 0 else { return }
      owner?.seek(f * self.length)
    }
    for v in [search, lyrics, like, prev, play, next, songBox, scrub] as [NSView] { addSubview(v) }
    widthAnchor.constraint(equalToConstant: Self.width).isActive = true
  }
  required init?(coder: NSCoder) { fatalError() }

  func setCover(_ image: NSImage?) {
    guard let image else {
      song.image = Self.placeholder
      return
    }
    song.image = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { r in
      NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).addClip()
      image.draw(in: r)
      return true
    }
  }

  /// The card follows the finger, fading as it goes.
  private func drag(_ dx: CGFloat) {
    song.highlight(abs(dx) < SwipeBox.tap)
    song.frame = songBox.bounds.offsetBy(dx: dx, dy: 0)
    song.alphaValue = 1 - min(0.6, abs(dx) / songBox.bounds.width)
  }

  private func settle() {
    let card = song, box = songBox.bounds
    guard card.frame != box || card.alphaValue != 1 else { return }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = calm ? 0 : 0.25
      ctx.timingFunction = ease
      ctx.allowsImplicitAnimation = true
      card.animator().frame = box
      card.animator().alphaValue = 1
    }
  }

  func update(_ s: State, duration: Double) {
    calm = s.calm
    let title = s.hasSong ? (s.artist.isEmpty ? s.title : "\(s.title) · \(s.artist)") : "Nothing playing"
    // Only a real skip slides, and only while the card is on show.
    if songId != nil, s.songId != songId, s.hasSong, !s.calm, !s.nowPlaying {
      slide(to: title, back: s.back)
    } else {
      song.title = title
    }
    songId = s.songId
    song.isEnabled = s.hasSong
    for b in [prev, play, next, like, lyrics] { b.isEnabled = s.hasSong }
    play.image = symbol(s.playing ? "pause.fill" : "play.fill", label: s.playing ? "Pause" : "Play")
    play.setAccessibilityLabel(s.playing ? "Pause" : "Play")
    like.image = symbol(s.liked ? "heart.fill" : "heart", label: s.liked ? "Unlike" : "Like")
    like.contentTintColor = s.liked ? s.accent : nil
    like.setAccessibilityLabel(s.liked ? "Unlike" : "Like")
    lyrics.contentTintColor = s.lyrics ? s.accent : nil
    length = s.length
    scrub.enabled = s.length > 0
    if !scrub.isDragging { scrub.value = s.length > 0 ? s.position / s.length : 0 }
    if nowPlaying != s.nowPlaying {
      nowPlaying = s.nowPlaying
      move(nowPlaying: s.nowPlaying, duration: duration)
    }
  }

  private func slide(to title: String, back: Bool) {
    let out = song, inc = spare, box = songBox.bounds
    let dx = back ? -box.width : box.width
    inc.title = title
    inc.image = Self.placeholder
    inc.frame = box.offsetBy(dx: dx, dy: 0)
    inc.alphaValue = 0
    inc.isHidden = false
    song = inc
    spare = out
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = slideSeconds
      ctx.timingFunction = ease
      ctx.allowsImplicitAnimation = true
      inc.animator().frame = box
      inc.animator().alphaValue = 1
      out.animator().frame = box.offsetBy(dx: -dx, dy: 0)
      out.animator().alphaValue = 0
    }, completionHandler: { [weak self] in
      // A quick second skip may have brought this card back already.
      guard let self, out !== self.song else { return }
      out.isHidden = true
      out.frame = self.songBox.bounds
    })
  }

  private func plan(_ np: Bool) -> [(NSView, NSRect, CGFloat)] {
    func r(_ x: CGFloat, _ w: CGFloat) -> NSRect { NSRect(x: x, y: 0, width: w, height: 30) }
    let t: CGFloat = np ? 112 : 58
    return [
      (search, r(0, 50), np ? 0 : 1),
      (lyrics, r(0, 50), np ? 1 : 0),
      (like, r(54, 50), np ? 1 : 0),
      (prev, r(t, 46), 1), (play, r(t + 50, 46), 1), (next, r(t + 100, 46), 1),
      (songBox, np ? r(262, 208) : r(208, 262), np ? 0 : 1),
      (scrub, np ? r(262, 208) : r(282, 208), np ? 1 : 0),
    ]
  }

  private func move(nowPlaying np: Bool, duration: Double) {
    let steps = plan(np)
    if duration == 0 {
      for (v, f, a) in steps {
        v.frame = f
        v.alphaValue = a
        v.isHidden = a == 0
      }
      song.frame = songBox.bounds
      return
    }
    for (v, _, a) in steps where a > 0 { v.isHidden = false }
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = duration
      ctx.timingFunction = ease
      ctx.allowsImplicitAnimation = true
      for (v, f, a) in steps {
        v.animator().frame = f
        v.animator().alphaValue = a
      }
    }, completionHandler: {
      // Faded out, so it must not take touches. A later switch may have brought it back.
      for (v, _, _) in steps where v.alphaValue == 0 { v.isHidden = true }
    })
  }
}

/// The song's box takes every touch itself, so its cards are only for looks:
/// it reports how far the finger has gone sideways, and on lifting, nil if
/// the touch was cancelled.
private final class SwipeBox: NSView {
  static let tap: CGFloat = 8 // less travel than this is a tap
  static let swipe: CGFloat = 40 // and at least this much is a skip; in between puts the card back
  var onMove: ((CGFloat) -> Void)?
  var onEnd: ((CGFloat?) -> Void)?
  private var startX: CGFloat?

  override init(frame: NSRect) {
    super.init(frame: frame)
    allowedTouchTypes = .direct
  }
  required init?(coder: NSCoder) { fatalError() }

  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

  private func travel(_ event: NSEvent, _ phase: NSTouch.Phase) -> CGFloat? {
    guard let startX, let t = event.touches(matching: phase, in: self).first else { return nil }
    return t.location(in: self).x - startX
  }

  override func touchesBegan(with event: NSEvent) {
    guard startX == nil, let t = event.touches(matching: .began, in: self).first else { return }
    startX = t.location(in: self).x
    onMove?(0)
  }

  override func touchesMoved(with event: NSEvent) {
    if let dx = travel(event, .moved) { onMove?(dx) }
  }

  override func touchesEnded(with event: NSEvent) {
    guard startX != nil else { return }
    let dx = travel(event, .ended)
    startX = nil
    onEnd?(dx ?? 0)
  }

  override func touchesCancelled(with event: NSEvent) {
    guard startX != nil else { return }
    startX = nil
    onEnd?(nil)
  }
}
