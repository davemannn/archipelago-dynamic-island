// Draws the visualizations on a whole display with the graphics chip, at the display's own resolution.
import AppKit
import Metal
import MetalKit

/// What a picture needs to know, and the drawing of one. It works on any texture.
final class HDShow {
    /// How loud the parts of the song are at this moment.
    struct Input {
        var picture = SoundPicture()
        var low: Float = 0, mid: Float = 0, high: Float = 0
        var isKick = false, isSnare = false
    }

    let device: MTLDevice
    private let library: MTLLibrary
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private var trails: [MTLTexture] = []
    private let grain: MTLTexture?
    private(set) var style = LineStyle.siri

    // Everything that has a memory. It moves with the clock, not with the number of pictures.
    private var time: Float = 0
    private var levels = [Float](repeating: 0, count: SoundPicture.bands)
    private var past: [[Float]] = [], sincePast: Float = 0
    private var waves = [Float](repeating: 0, count: 256 * 5), sinceWave: Float = 0
    private var bands: [Float] = [0, 0, 0], loud: Float = 0
    private var swells = [Float](repeating: 0, count: 6)
    private var caps = [Float](repeating: 0, count: 128), falls = [Float](repeating: 0, count: 128)
    private var strings = [(size: Float, place: Float, age: Float)](repeating: (0, 0.5, 0), count: 4)
    private var beats: [(x: Float, tall: Float, tone: Float)] = []
    private var fuel = [Float](repeating: 0, count: 64)
    private var pushes: [(place: Float, size: Float)] = []
    private var next = 0
    private var shown: Float = 0
    private var colors = [SIMD4<Float>](repeating: SIMD4(1, 1, 1, 1), count: 6), wanted: [SIMD4<Float>] = []

    init(device: MTLDevice, library: MTLLibrary) {
        self.device = device
        self.library = library
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 256, height: 256, mipmapped: false)
        grain = device.makeTexture(descriptor: plan)
        let random = (0..<256 * 256).map { _ in UInt8.random(in: 0...255) }
        grain?.replace(region: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0, withBytes: random, bytesPerRow: 256)
    }

    /// Nothing left to see moving.
    var isStill: Bool { loud < 0.004 && pushes.isEmpty && beats.isEmpty && levels.allSatisfy { $0 < 0.004 } && (style != .bars || caps.allSatisfy { $0 < 0.004 })
        && strings.allSatisfy { $0.size < 0.3 } && shown >= 1 }

    func use(_ colors: [NSColor]) {
        let list = colors.compactMap { $0.usingColorSpace(.sRGB) }.map { SIMD4(Float($0.redComponent), Float($0.greenComponent), Float($0.blueComponent), 1) }
        guard !list.isEmpty else { return }
        wanted = (0..<6).map { list[$0 % list.count] }
        if time == 0 { self.colors = wanted }
    }

    func use(_ style: LineStyle) {
        guard style != self.style else { return }
        self.style = style
        shown = 0                            // fades in
        beats = []
        trails = []
    }

    /// A key, or the pointer at a place from 0 to 1.
    func push(at place: Float) {
        next += 1
        switch style {
        case .strings:
            pluck(next % 4, at: place, by: 1)
            pluck((next + 1) % 4, at: place, by: 0.45)
        case .pulse: beat(from: place, tall: 1)
        default: pushes.append((place, 0.9))
        }
    }

    private func pluck(_ index: Int, at place: Float, by size: Float) {
        strings[index] = (max(size * 210, strings[index].size * 0.6), min(0.88, max(0.12, place)), 0)
    }
    private func beat(from place: Float, tall: Float) {
        guard beats.count < 10 else { return }
        beats.append((place, tall, Float(next % 6) / 6))
    }

    private func advance(_ heard: Input, by seconds: Float) {
        time += seconds
        shown = min(1, shown + seconds * 3)
        let steps = seconds * 30             // the speeds below were chosen at 30 pictures a second
        var input = heard
        for push in pushes {
            for index in input.picture.spectrum.indices {
                let away = (Float(index) / Float(SoundPicture.bands) - push.place) * 14
                input.picture.spectrum[index] = min(1, input.picture.spectrum[index] + push.size * exp(-away * away))
            }
            for index in input.picture.wave.indices {
                let x = Float(index) / 256, away = (x - push.place) * 9
                input.picture.wave[index] += sin(x * 90 + time * 20) * push.size * exp(-away * away) * 0.7
            }
            input.low = min(1, input.low + push.size * 0.5)
            input.mid = min(1, input.mid + push.size * 0.35)
        }
        pushes = pushes.map { ($0.place, $0.size * pow(0.86, steps)) }.filter { $0.size > 0.02 }

        func follow(_ value: inout Float, _ target: Float, up: Float, down: Float) {
            value += (target - value) * (1 - pow(1 - (target > value ? up : down), steps))
        }
        for index in levels.indices { follow(&levels[index], input.picture.spectrum[index], up: 0.7, down: 0.16) }
        for (index, target) in [input.low, input.mid, input.high].enumerated() { follow(&bands[index], target, up: 0.65, down: 0.2) }
        follow(&loud, max(input.low, input.mid, input.high, input.picture.spectrum.max()! * 0.8), up: 0.6, down: 0.12)
        for index in colors.indices where wanted.count == 6 { colors[index] += (wanted[index] - colors[index]) * min(1, seconds * 5) }

        // The wave, a little smoother than it comes in, moves to its next shape rather than jumping.
        sinceWave += seconds
        if sinceWave > 1 / 28 {
            sinceWave = 0
            waves.replaceSubrange(256..., with: Array(waves[..<(256 * 4)]))
        }
        let wave = input.picture.wave
        for index in 0..<256 {
            let a = wave[max(0, index - 2)], b = wave[max(0, index - 1)], c = wave[index], d = wave[min(255, index + 1)], e = wave[min(255, index + 2)]
            waves[index] += ((a + b * 2 + c * 3 + d * 2 + e) / 9 - waves[index]) * min(1, seconds * 45)
        }

        sincePast += seconds
        if sincePast > 1 / 32 {
            sincePast = 0
            past.append(levels)
            if past.count > 13 { past.removeFirst() }
        }
        if input.isKick || input.isSnare {
            next += 1
            if style == .strings {
                if input.isKick { pluck(next % 2, at: .random(in: 0.3...0.7), by: 1) }
                if input.isSnare { pluck(2 + next % 2, at: .random(in: 0.15...0.85), by: 0.62) }
            }
            if style == .pulse { beat(from: -0.05, tall: input.isKick ? 1 : 0.5) }
        }
        for index in strings.indices {
            strings[index].age += seconds
            strings[index].size *= exp(-seconds * 3.1)
        }
        beats = beats.map { ($0.x + seconds * 0.6, $0.tall, $0.tone) }.filter { $0.x < 1.06 }
    }

    private func level(_ place: Float) -> Float {
        let at = min(max(0, place), 1) * Float(levels.count - 1), whole = Int(at), part = at - Float(whole)
        return levels[whole] * (1 - part) + levels[min(levels.count - 1, whole + 1)] * part
    }

    /// The numbers only this style needs.
    private func extras(_ size: CGSize, _ seconds: Float) -> (numbers: [Float], count: Int) {
        let steps = seconds * 30
        switch style {
        case .siri, .glow, .waves:
            let rest: Float = style == .siri ? 0.10 : style == .glow ? 0 : 0.22, parts = style == .siri ? [0, 1, 0, 2, 1, 2] : [0, 1, 2, 1, 0, 2]
            for index in swells.indices {
                let target = rest + (1 - rest) * bands[parts[index]] * [1, 0.85, 0.75][parts[index]]
                swells[index] += (target - swells[index]) * min(1, steps * (target > swells[index] ? 0.5 : 0.18))
            }
            return (swells, 6)
        case .strings:
            return (strings.flatMap { [$0.size * Float(size.height) / 900, $0.place, cos($0.age * 2 * .pi * 8.7)] }, 4)
        case .pulse: return (beats.flatMap { [$0.x * Float(size.width), $0.tall, $0.tone] } + [0], beats.count)
        case .bars:
            let count = min(128, max(24, Int(size.width / 20)))
            var all = [Float](repeating: 0, count: 256)
            for index in 0..<count {
                let value = level(Float(index) / Float(count - 1))
                // The caps hang for a moment, then drop faster and faster.
                if value >= caps[index] { caps[index] = value; falls[index] = -0.012 } else {
                    falls[index] += 0.0028 * steps
                    caps[index] = max(value, caps[index] - max(0, falls[index]) * steps)
                }
                all[index] = value
                all[128 + index] = caps[index]
            }
            return (all, count)
        case .ocean:
            var all: [Float] = []
            for layer in 0..<4 {
                let row = past.isEmpty ? levels : past[max(0, past.count - 1 - layer * 4)]     // older sound lies further back
                let drift = sin(time * (0.5 + Float(layer) * 0.2) + Float(layer) * 2) * 0.06
                for index in 0..<64 {
                    let x = Float(index) / 63, at = min(1, abs(x - 0.5 + drift) * 2) * Float(row.count - 1)
                    let near = max(0, Int(at) - 3)...min(row.count - 1, Int(at) + 3)
                    let value = row[near].reduce(0, +) / Float(near.count) * (0.8 + 0.2 * sin(x * 14 + time * 2 + Float(layer)))
                    all.append(value * (1 - Float(layer) * 0.12))
                }
            }
            return (all, 64)
        case .fire:
            for index in 0..<64 {
                let place = abs(Float(index) / 63 - 0.5) * 2, target = (level(place - 0.03) + level(place) + level(place + 0.03)) / 3
                fuel[index] += (target - fuel[index]) * min(1, steps * (target > fuel[index] ? 0.34 : 0.09))
            }
            return (fuel, 64)
        default: return ([0], 0)
        }
    }

    private func pipeline(_ name: String, _ format: MTLPixelFormat, addsLight: Bool = false) -> MTLRenderPipelineState? {
        let key = "\(name) \(format.rawValue)"
        if let made = pipelines[key] { return made }
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: addsLight ? "ribbon" : "whole")
        plan.fragmentFunction = library.makeFunction(name: name)
        plan.colorAttachments[0].pixelFormat = format
        if addsLight {
            plan.colorAttachments[0].isBlendingEnabled = true
            plan.colorAttachments[0].destinationRGBBlendFactor = .one
        }
        let made = try? device.makeRenderPipelineState(descriptor: plan)
        pipelines[key] = made
        return made
    }

    private var shader: String {
        switch style {
        case .waves: return "threads"
        default: return style.rawValue
        }
    }

    /// Moves on by some time and draws into a texture. `scale` is how many of its pixels make a point.
    func draw(_ input: Input, seconds: Double, into target: MTLTexture, scale: CGFloat, isClassic: Bool, with commands: MTLCommandBuffer) {
        let seconds = Float(min(0.1, seconds)), size = CGSize(width: CGFloat(target.width) / scale, height: CGFloat(target.height) / scale)
        advance(input, by: seconds)
        let extra = extras(size, seconds)
        func pass(_ name: String, to texture: MTLTexture, scale: CGFloat, from trail: MTLTexture? = nil, loop strength: Float = 0) {
            let plan = MTLRenderPassDescriptor()
            plan.colorAttachments[0].texture = texture
            plan.colorAttachments[0].loadAction = .dontCare
            plan.colorAttachments[0].storeAction = .store
            guard let pipeline = pipeline(name, texture.pixelFormat), let encoder = commands.makeRenderCommandEncoder(descriptor: plan) else { return }
            let now: [Float] = [Float(size.width), Float(size.height), Float(scale), time, bands[0], bands[1], bands[2], min(1, loud),
                                isClassic ? 1 : 0, shown, Float(extra.count), seconds * 30, strength]
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(now, length: now.count * 4, index: 0)
            encoder.setFragmentBytes(colors, length: 6 * 16, index: 1)
            encoder.setFragmentBytes(levels, length: levels.count * 4, index: 2)
            encoder.setFragmentBuffer(device.makeBuffer(bytes: waves, length: waves.count * 4), offset: 0, index: 3)
            encoder.setFragmentBytes(extra.numbers, length: extra.numbers.count * 4, index: 4)
            encoder.setFragmentTexture(grain, index: 1)
            if let trail { encoder.setFragmentTexture(trail, index: 0) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if strength > 0, let ribbon = self.pipeline("loop", texture.pixelFormat, addsLight: true) {
                encoder.setRenderPipelineState(ribbon)
                encoder.setVertexBytes(now, length: now.count * 4, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 962)
            }
            encoder.endEncoding()
        }
        guard style == .alchemy else { return pass(shader, to: target, scale: scale) }
        // Only the fading smoke is kept at half the size. The lines on top are drawn at full size.
        let width = target.width / 2, height = target.height / 2
        if trails.first?.width != width || trails.first?.height != height {
            let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
            plan.usage = [.renderTarget, .shaderRead]
            plan.storageMode = .private
            trails = (0..<2).compactMap { _ in device.makeTexture(descriptor: plan) }
            for trail in trails {            // new memory can hold anything
                let clear = MTLRenderPassDescriptor()
                clear.colorAttachments[0].texture = trail
                clear.colorAttachments[0].loadAction = .clear
                clear.colorAttachments[0].storeAction = .store
                commands.makeRenderCommandEncoder(descriptor: clear)?.endEncoding()
            }
        }
        guard trails.count == 2 else { return }
        pass("stir", to: trails[1], scale: scale / 2, from: trails[0], loop: 0.36 * seconds * 30)
        trails.swapAt(0, 1)
        pass("alchemy", to: target, scale: scale, from: trails[0], loop: 0.9)
    }
}
