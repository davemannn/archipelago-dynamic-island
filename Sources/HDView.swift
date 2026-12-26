// The visualizer view for a whole display: listens to the song and draws a new picture 60 times a second.
import AppKit
import Combine
import MetalKit
import SwiftUI

@MainActor
final class HDView: MTKView {
    private static let shared: (device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do { return (device, queue, try device.makeLibrary(source: HDShaders.source, options: nil)) } catch {
            NSLog("Archipelago: the full-screen pictures don't compile here: %@", "\(error)")
            return nil
        }
    }()
    static var isPossible: Bool { shared != nil }

    private let show: HDShow
    private let queue: MTLCommandQueue
    private var heard: Sound?
    private var heardAt = 0.0, isListening = false
    private var before = 0.0, restless = 0.0
    private var changes: [AnyCancellable] = []
    private var monitor: Any?
    private var lastX: CGFloat = 0
    // If this Mac can't keep up, the picture gets a little less fine rather than jerky.
    private var fineness: CGFloat = 1, slow = 0.0, chipTime = 0.0

    static func make() -> HDView? { shared.map { HDView($0.device, $0.queue, $0.library) } }

    private init(_ device: MTLDevice, _ queue: MTLCommandQueue, _ library: MTLLibrary) {
        show = HDShow(device: device, library: library)
        self.queue = queue
        super.init(frame: .zero, device: device)
        colorPixelFormat = .bgra8Unorm
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        preferredFramesPerSecond = 60
        autoResizeDrawable = false
        framebufferOnly = true
        layer?.isOpaque = true
    }
    required init(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        changes = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        Beat.shared.remove(self)
        isListening = false
        guard window != nil else { return isPaused = true }
        for change in [NowPlaying.shared.objectWillChange, Prefs.shared.objectWillChange] {
            changes.append(change.receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.follow() } })
        }
        if Prefs.shared.linesTyping {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { if !event.isARepeat { self?.push(at: .random(in: 0.12...0.88)) } }
                return event
            }
        }
        follow()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        fit()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fit()
    }
    private func fit() {
        let scale = (window?.backingScaleFactor ?? 2) * fineness
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if size.width >= 1, size.height >= 1, drawableSize != size { drawableSize = size }
    }

    /// The music, the style or the colours changed.
    private func follow() {
        show.use(Prefs.shared.linesStyle)
        show.use(Prefs.shared.linesPaint.colors)
        let listens = plays && Prefs.shared.linesBeat && Beat.isPossible
        if listens != isListening {
            isListening = listens
            if listens { Beat.shared.add(self) { [weak self] in self?.hear($0) } } else { Beat.shared.remove(self) }
        }
        wake()
    }

    private var plays: Bool { NowPlaying.shared.isPlaying && Prefs.shared.linesMusic && !Motion.isReduced }

    private func hear(_ sound: Sound) {
        var sound = sound
        // A beat must not get lost between two pictures.
        sound.isKick = sound.isKick || heard?.isKick == true
        sound.isSnare = sound.isSnare || heard?.isSnare == true
        heard = sound
        heardAt = CACurrentMediaTime()
    }

    private func wake() {
        restless = CACurrentMediaTime()
        if isPaused { before = 0; isPaused = false }
    }

    private func push(at place: CGFloat) {
        guard !Motion.isReduced else { return }
        show.push(at: Float(place))
        wake()
    }

    override func mouseDown(with event: NSEvent) { slide(event, isNew: true) }
    override func mouseDragged(with event: NSEvent) { slide(event, isNew: false) }
    private func slide(_ event: NSEvent, isNew: Bool) {
        let x = convert(event.locationInWindow, from: nil).x
        guard isNew || abs(x - lastX) > 40 else { return }
        lastX = x
        push(at: min(0.98, max(0.02, x / max(1, bounds.width))))
    }

    private var input: HDShow.Input {
        let now = CACurrentMediaTime()
        guard plays else { return HDShow.Input() }
        if let heard, now - heardAt < 2 {
            guard now - heardAt < 0.3 else { return HDShow.Input() }
            self.heard?.isKick = false
            self.heard?.isSnare = false
            return HDShow.Input(picture: heard.picture, low: Float(heard.low), mid: Float(heard.mid), high: Float(heard.high),
                                isKick: heard.isKick, isSnare: heard.isSnare)
        }
        // macOS lets nothing through, so a rhythm of its own.
        let made = SoundPicture.madeUp(at: now), was = SoundPicture.madeUp(at: before)
        return HDShow.Input(picture: made, low: made.low, mid: made.spectrum[30..<60].max()! * 0.8, high: made.spectrum[60...].max()! * 0.7,
                            isKick: made.low - was.low > 0.3, isSnare: Int(now * 2 + 0.5) != Int(before * 2 + 0.5) && Int(now * 2) % 2 == 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        let now = CACurrentMediaTime()
        guard window != nil, let drawable = currentDrawable, let commands = queue.makeCommandBuffer() else { return }
        let sound = input, seconds = before == 0 ? 1 / 60 : now - before
        before = now
        // Reduce Motion gets one still picture, faded in at once.
        for _ in 0..<(Motion.isReduced ? 12 : 0) {
            if let first = queue.makeCommandBuffer() {
                show.draw(sound, seconds: 0.05, into: drawable.texture, scale: CGFloat(drawable.texture.width) / max(1, bounds.width),
                          isClassic: Prefs.shared.linesPaint == .classic, with: first)
                first.commit()
            }
        }
        show.draw(sound, seconds: Motion.isReduced ? 0 : seconds, into: drawable.texture, scale: CGFloat(drawable.texture.width) / max(1, bounds.width),
                  isClassic: Prefs.shared.linesPaint == .classic, with: commands)
        commands.present(drawable)
        commands.addCompletedHandler { [weak self] done in
            let took = done.gpuEndTime - done.gpuStartTime
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.took(took, between: seconds) } }
        }
        commands.commit()
        if plays || !show.isStill { restless = now }
        if Motion.isReduced || now - restless > 3 { isPaused = true }
    }

    private func took(_ chip: Double, between seconds: Double) {
        chipTime += (chip - chipTime) * 0.05
        slow = seconds > 1 / 45 && chipTime > 0.012 ? slow + seconds : max(0, slow - seconds)
        guard slow > 1.5, fineness > 0.55 else { return }
        slow = 0
        fineness *= 0.8
        fit()
    }
}

/// For SwiftUI. Macs that can't do this get the same lines as the island.
struct HDPicture: View {
    private struct Picture: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { HDView.make() ?? NSView() }
        func updateNSView(_ view: NSView, context: Context) {}
    }
    var body: some View {
        if HDView.isPossible { Picture() } else { LinesPicture(isExpanded: true) }
    }
}
