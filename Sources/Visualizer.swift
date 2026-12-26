// Visualizations in the spirit of the old music players: bars with falling caps, an oscilloscope, fire
// and friends. Each frame is a small picture, drawn only while there is something to show.
import Accelerate
import simd
import AppKit

/// The shape of the sound at one moment.
struct SoundPicture {
    static let bands = 96, points = 256
    var spectrum = [Float](repeating: 0, count: bands)      // bass to treble, 0 to 1
    var wave = [Float](repeating: 0, count: points)         // -1 to 1
    var low: Float = 0

    /// Something to look at when macOS doesn't let the song through.
    static func madeUp(at time: Double) -> SoundPicture {
        var made = SoundPicture()
        let t = Float(time.truncatingRemainder(dividingBy: 10_000))
        let pulse = exp(-(t * 2).truncatingRemainder(dividingBy: 1) * 3)
        made.low = pulse * 0.8
        for index in 0..<bands {
            let x = Float(index) / Float(bands)
            let hills = sin(x * 9 + t * 1.7) * sin(x * 23 - t * 2.3) * 0.5 + 0.5
            made.spectrum[index] = min(1, hills * (0.75 - x * 0.4) + pulse * max(0, 0.45 - x * 2))
        }
        for index in 0..<points {
            let x = Float(index) / Float(points) * 2 * .pi
            made.wave[index] = (sin(x * 3 + t * 5) * 0.5 + sin(x * 7 - t * 3) * 0.3) * (0.4 + pulse * 0.6)
        }
        return made
    }
}

/// Turns the latest samples into a spectrum and a steady piece of the wave.
struct SpectrumReader {
    private static let size = 2048
    private let rate: Double
    private let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
    private var window = [Float](repeating: 0, count: size)
    private var latest = [Float](repeating: 0, count: size)
    private var at = 0
    private var peak: Float = 0.001, wavePeak: Float = 0.001

    init(rate: Double) {
        self.rate = rate
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
    }
    func close() { if let setup { vDSP_destroy_fftsetup(setup) } }

    mutating func add(_ samples: UnsafePointer<Float>, count: Int, stride: Int) {
        for index in 0..<count {
            latest[at] = samples[index * stride]
            at = (at + 1) % Self.size
        }
    }

    mutating func read() -> SoundPicture {
        var picture = SoundPicture()
        guard let setup else { return picture }
        let size = Self.size, half = size / 2
        let ordered = Array(latest[at...] + latest[..<at])

        // Spectrum
        var real = [Float](repeating: 0, count: half), imaginary = real, power = real
        let shaped = vDSP.multiply(ordered, window)
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                shaped.withUnsafeBufferPointer { samples in
                    samples.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                split.imagp[0] = 0
                vDSP_zvabs(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        var loudest: Float = 0
        var bands = [Float](repeating: 0, count: SoundPicture.bands)
        for index in 0..<SoundPicture.bands {
            // From 40 Hz to 14 kHz, each step the same musical distance.
            let from = 40 * pow(350, Double(index) / Double(SoundPicture.bands)), to = from * pow(350, 1 / Double(SoundPicture.bands))
            let first = from / rate * Double(size), last = to / rate * Double(size)
            var value: Float
            if last - first < 1 {
                let whole = Int(first), part = Float(first - Double(whole))
                value = power[whole] * (1 - part) + power[min(half - 1, whole + 1)] * part
            } else {
                value = power[Int(first)...min(half - 1, Int(last))].max() ?? 0
            }
            value *= Float((from / 200).squareRoot())       // treble is quieter in every song
            bands[index] = value
            loudest = max(loudest, value)
        }
        peak = max(loudest, peak * 0.995, 0.01)
        for index in bands.indices { picture.spectrum[index] = min(1, max(0, 1 + 20 * log10(max(bands[index], 1e-7) / peak) / 42)) }

        // Wave, starting where it crosses zero, so it stands still on a steady tone.
        let start = (1..<half).first { ordered[$0 - 1] < 0 && ordered[$0] >= 0 } ?? 0
        let loud = ordered.map(abs).max() ?? 0
        wavePeak = max(loud, wavePeak * 0.99, 0.0005)
        for index in 0..<SoundPicture.points { picture.wave[index] = ordered[start + index * 4 % half] / wavePeak }
        picture.low = picture.spectrum[2..<16].reduce(0, +) / 14
        return picture
    }
}

// MARK: - Painting

/// Draws one style, frame after frame, from what it heard.
final class Painter {
    let style: LineStyle
    let size: CGSize
    private let width: Int, height: Int, scale: CGFloat
    private let context: CGContext
    private let pixels: UnsafeMutablePointer<UInt8>
    private var colors: [SIMD3<Float>]
    private var shades: [SIMD3<Float>] = []          // all the way round the colours, mixed once
    private let isClassic: Bool
    private var levels = [Float](repeating: 0, count: SoundPicture.bands)
    private var caps: [Float] = [], capSpeeds: [Float] = []
    private var pastLevels: [[Float]] = []
    private var heat: [Float] = [], dice: UInt64 = 0x9E37_79B9_7F4A_7C15
    private var trail: [SIMD3<Float>] = []
    private var rings: [(far: Float, angle: Float)] = []
    private var time: Float = 0
    private var bass: Float = 0
    /// Nothing left to see moving.
    var isStill: Bool { levels.allSatisfy { $0 < 0.01 } && caps.allSatisfy { $0 < 0.01 } }

    init?(style: LineStyle, size: CGSize, colors: [NSColor], isClassic: Bool) {
        // Fire and the like look right a bit soft. Lines and bars need every pixel.
        let isSharp = style == .bars || style == .scope
        scale = isSharp ? 2 : style == .fire ? 0.5 : 1
        width = max(8, Int(size.width * scale))
        height = max(8, Int(size.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue),     // blue first, which needs no conversion
              let data = context.data else { return nil }
        self.style = style
        self.size = size
        self.context = context
        self.isClassic = isClassic
        pixels = data.assumingMemoryBound(to: UInt8.self)
        self.colors = colors.compactMap { $0.usingColorSpace(.sRGB) }
            .map { SIMD3(Float($0.redComponent), Float($0.greenComponent), Float($0.blueComponent)) }
        if self.colors.isEmpty { self.colors = [SIMD3(1, 1, 1)] }
        let list = self.colors
        shades = (0..<512).map { step in
            let at = Float(step) / 512 * Float(list.count), whole = Int(at), part = at - Float(whole)
            return list[whole] * (1 - part) + list[(whole + 1) % list.count] * part
        }
        switch style {
        case .fire: heat = [Float](repeating: 0, count: width * height)
        case .alchemy: trail = [SIMD3<Float>](repeating: .zero, count: width * height)
        case .battery:
            // One round pattern, mirrored side by side along the bar.
            let part = min(Float(height) * 3, Float(width))     // on a whole screen there is room for one
            for y in 0..<height {
                for x in 0..<width {
                    var across = Float(x).truncatingRemainder(dividingBy: part * 2)
                    if across > part { across = part * 2 - across }
                    let dx = (across - part / 2) / Float(height), dy = (Float(y) + 0.5) / Float(height) - 0.5
                    rings.append(((dx * dx + dy * dy).squareRoot(), atan2(dy, dx)))
                }
            }
        default: break
        }
    }

    /// The next picture.
    func paint(_ sound: SoundPicture) -> CGImage? {
        time += 1 / 30
        for index in levels.indices {
            let now = sound.spectrum[index]
            levels[index] = now > levels[index] ? levels[index] + (now - levels[index]) * 0.7 : max(now, levels[index] * 0.86 - 0.004)
        }
        bass += (max(sound.low, 0) - bass) * 0.5
        switch style {
        case .bars: bars()
        case .scope: scope(sound.wave)
        case .ocean: ocean()
        case .fire: fire()
        case .alchemy: alchemy(sound.wave)
        default: battery()
        }
        return context.makeImage()
    }

    /// The level at a place along the bar, from 0 to 1.
    private func level(_ place: Float) -> Float {
        let at = min(max(0, place), 1) * Float(levels.count - 1), whole = Int(at), part = at - Float(whole)
        return levels[whole] * (1 - part) + levels[min(levels.count - 1, whole + 1)] * part
    }

    /// The colours one after another, round and round.
    private func color(_ place: Float) -> SIMD3<Float> {
        shades[Int((place - place.rounded(.down)) * 512) & 511]
    }

    private func cg(_ color: SIMD3<Float>, _ alpha: Float = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: CGFloat(alpha))
    }

    private func clear() {
        context.setFillColor(.black)
        context.setBlendMode(.normal)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }

    private func put(_ index: Int, _ color: SIMD3<Float>) {
        let value = simd_clamp(color, .zero, SIMD3(repeating: 1)) * 255
        pixels[index * 4] = UInt8(value.z)
        pixels[index * 4 + 1] = UInt8(value.y)
        pixels[index * 4 + 2] = UInt8(value.x)
        pixels[index * 4 + 3] = 255
    }

    /// A whole pixel, as the four bytes in memory.
    private func packed(_ color: SIMD3<Float>) -> UInt32 {
        let value = simd_clamp(color, .zero, SIMD3(repeating: 1)) * 255
        return UInt32(value.z) | UInt32(value.y) << 8 | UInt32(value.x) << 16 | 255 << 24
    }

    // Bars and the scope write their pixels themselves. Core Graphics took four times as long.
    private func withWords(_ work: (UnsafeMutablePointer<UInt32>) -> Void) {
        UnsafeMutableRawPointer(pixels).withMemoryRebound(to: UInt32.self, capacity: width * height, work)
    }

    // MARK: Bars

    private func bars() {
        let step = Int(6 * scale), thick = Int(4 * scale), count = max(1, width / step)
        if caps.count != count { caps = [Float](repeating: 0, count: count); capSpeeds = caps }
        let room = Float(height) - 3 * Float(scale), line = max(1, Int(scale)), white = packed(SIMD3(repeating: 0.86))
        // Green, yellow and red by height, as it used to be. Other colours go along the bar.
        let byRow = (0..<height).map { row -> UInt32 in
            let at = max(0, Float(row) / Float(height) - 0.3) / 0.7 * 2, from = min(1, Int(at)), part = min(1, at - Float(from))
            return packed(colors[from % colors.count] * (1 - part) + colors[(from + 1) % colors.count] * part)
        }
        withWords { words in
            words.update(repeating: 0xFF00_0000, count: width * height)
            for index in 0..<count {
                let place = Float(index) / Float(max(1, count - 1)), value = level(place)
                // The caps hang for a moment, then drop faster and faster.
                if value >= caps[index] { caps[index] = value; capSpeeds[index] = -0.012 } else {
                    capSpeeds[index] += 0.0028
                    caps[index] = max(value, caps[index] - max(0, capSpeeds[index]))
                }
                let own = packed(color(place * 0.98)), top = max(line, Int(room * value)), cap = min(height - line, Int(room * caps[index]) + line)
                for row in 0..<top {
                    let start = words + (height - 1 - row) * width + index * step
                    start.update(repeating: isClassic ? byRow[row] : own, count: thick)
                }
                for row in cap..<cap + line { (words + (height - 1 - row) * width + index * step).update(repeating: white, count: thick) }
            }
        }
    }

    // MARK: Scope

    /// Like the green tube: the beam leaves a glow that dies away.
    private func scope(_ wave: [Float]) {
        // Two of a pixel's colours at a time, all of them to 150/256.
        let count = width * height
        withWords { words in
            for index in 0..<count {
                let word = words[index]
                let outer = ((word & 0x00FF_00FF) &* 150) >> 8 & 0x00FF_00FF, green = ((word >> 8 & 0xFF) &* 150) & 0xFF00
                words[index] = 0xFF00_0000 | outer | green
            }
        }
        let middle = Float(height) / 2, loud = min(1, 0.15 + levels.max()!) * (middle - 2 * Float(scale)), beam = 0.8 * Float(scale), glow = 3.2 * Float(scale)
        func y(_ x: Int) -> Float {
            let place = Float(x) / Float(width - 1), at = place * Float(wave.count - 1), whole = min(wave.count - 2, Int(at)), part = at - Float(whole)
            // Quiet at both ends, so it runs into the line.
            return middle - (wave[whole] * (1 - part) + wave[whole + 1] * part) * min(1, min(place, 1 - place) * 12) * loud
        }
        var before = y(0)
        for x in 0..<width {
            let now = y(x), low = min(before, now), high = max(before, now), shade = isClassic ? colors[0] : color(Float(x) / Float(width) * 0.8 + time * 0.06)
            before = now
            for row in max(0, Int(low - glow))...max(0, min(height - 1, Int(high + glow))) {
                let away = max(0, max(low - Float(row), Float(row) - high))
                let light = max(min(1, max(0, beam + 0.5 - away)), 0.3 * max(0, 1 - away / glow))
                guard light > 0 else { continue }
                let value = shade * (light * 255), at = (row * width + x) * 4
                pixels[at] = max(pixels[at], UInt8(min(255, value.z)))
                pixels[at + 1] = max(pixels[at + 1], UInt8(min(255, value.y)))
                pixels[at + 2] = max(pixels[at + 2], UInt8(min(255, value.x)))
            }
        }
    }

    // MARK: Ocean mist

    private func ocean() {
        clear()
        pastLevels.append(levels)
        if pastLevels.count > 13 { pastLevels.removeFirst() }
        context.setBlendMode(.plusLighter)
        let middle = CGFloat(height) / 2
        for layer in 0..<4 {
            // Older sound lies further back, wider and fainter.
            let past = pastLevels[max(0, pastLevels.count - 1 - layer * 4)]
            let drift = sin(time * (0.5 + Float(layer) * 0.2) + Float(layer) * 2) * 0.06
            var tops: [CGPoint] = []
            for index in 0...64 {
                let x = Float(index) / 64
                // Bass in the middle, treble at both ends.
                let at = min(1, abs(x - 0.5 + drift) * 2) * Float(past.count - 1)
                let near = max(0, Int(at) - 2)...min(past.count - 1, Int(at) + 2)
                let value = past[near].reduce(0, +) / Float(near.count) * (0.8 + 0.2 * sin(x * 14 + time * 2 + Float(layer)))
                tops.append(CGPoint(x: CGFloat(x) * CGFloat(width), y: CGFloat(value * (1 - Float(layer) * 0.12)) * middle * 0.96 + scale * 0.6))
            }
            let path = CGMutablePath()
            path.addLines(between: tops.map { CGPoint(x: $0.x, y: middle + $0.y) } + tops.reversed().map { CGPoint(x: $0.x, y: middle - $0.y) })
            path.closeSubpath()
            let shade = color(Float(layer) / Float(max(4, colors.count)) + time * 0.02)
            context.addPath(path)
            context.setFillColor(cg(shade, 0.34 - Float(layer) * 0.05))
            context.fillPath()
            context.addPath(path)
            context.setLineWidth(scale * 0.8)
            context.setStrokeColor(cg(shade, 0.55 - Float(layer) * 0.12))
            context.strokePath()
        }
    }

    // MARK: Fire storm

    private func fire() {
        if height > 80 { tongues() } else {
            let cooling = 1 - 1.5 / Float(height)
            for y in stride(from: height - 1, to: 0, by: -1) {
                for x in 0..<width {
                    let below = (y - 1) * width
                    let left = heat[below + max(0, x - 1)], right = heat[below + min(width - 1, x + 1)]
                    heat[y * width + x] = (left + heat[below + x] * 2 + right) / 4 * cooling
                }
            }
        }
        for x in 0..<width {
            // Mirrored, so the deep notes burn in the middle.
            let place = abs(Float(x) / Float(width) - 0.5) * 2
            let fuel = pow(level(place), 1.4) * 1.5 + 0.06
            heat[x] = height > 80 ? min(1.35, heat[x] * 0.8 + fuel * .random(in: 0.1...0.4))
                : min(1.35, heat[x] * 0.35 + fuel * .random(in: 0.35...1.0))
        }
        let ramp: [SIMD3<Float>] = isClassic
            ? [.zero, SIMD3(0.45, 0.05, 0), SIMD3(1, 0.32, 0), SIMD3(1, 0.80, 0.10), SIMD3(1, 1, 0.85)]
            : [.zero, colors[0] * 0.6, colors[1 % colors.count], colors[2 % colors.count], SIMD3(1, 0.97, 0.94)]
        for y in 0..<height {
            for x in 0..<width {
                let value = min(0.999, max(0, heat[y * width + x])) * 4, whole = Int(value), part = value - Float(whole)
                put((height - 1 - y) * width + x, ramp[whole] * (1 - part) + ramp[whole + 1] * part)      // the first row is the top one
            }
        }
    }

    /// With room to climb, every bit of heat goes up on a slightly different way and loses a bit, or nothing.
    private func tongues() {
        let loss = 1.7 / Float(height), wide = width
        heat.withUnsafeMutableBufferPointer { heat in
            for _ in 0..<3 {
                for y in stride(from: height - 1, to: 0, by: -1) {
                    // A draught that moves up through the flames, and takes them to one side or the other.
                    let draught = sin(Float(y) * 0.11 - time * 9) + sin(Float(y) * 0.047 - time * 5.3)
                    let push = UInt64(max(0, min(255, 128 + draught * 50)))
                    for x in 0..<wide {
                        dice ^= dice << 13
                        dice ^= dice >> 7
                        dice ^= dice << 17
                        let aside = dice >> 56 & 1 == 0 ? 0 : dice >> 40 & 255 < push ? -1 : 1, cold = Float(dice >> 50 & 3) / 3
                        let from = min(wide - 2, max(1, x + aside)) + (y - 1) * wide
                        let warmth = heat[from] * 0.7 + (heat[from - 1] + heat[from + 1]) * 0.15
                        heat[y * wide + x] = max(0, warmth - loss * cold)
                    }
                }
            }
        }
    }

    // MARK: Alchemy

    private func alchemy(_ wave: [Float]) {
        // The last picture, stirred, turned and a little darker. New light goes on top.
        var next = trail
        let middle = Float(width) / 2, tall = Float(height)
        for y in 0..<height {
            let bend = sin(Float(y) * 9 / tall + time * 1.3) * 1.6
            for x in 0..<width {
                let fx = Float(x) + bend + (middle - Float(x)) * 0.006
                let fy = Float(y) + sin(Float(x) * 0.045 + time * 1.9) * (0.5 + bass * 1.2) + (tall / 2 - Float(y)) * 0.03
                let sx = min(max(0, fx), Float(width) - 1.001), sy = min(max(0, fy), tall - 1.001)
                let ix = Int(sx), iy = Int(sy), px = sx - Float(ix), py = sy - Float(iy), at = iy * width + ix
                let upper = trail[at] * (1 - px) + trail[at + 1] * px
                let lower = trail[at + width] * (1 - px) + trail[at + width + 1] * px
                next[y * width + x] = (upper * (1 - py) + lower * py) * 0.93
            }
        }
        func light(_ x: Float, _ y: Float, _ shade: SIMD3<Float>) {
            let ix = Int(x), iy = Int(y)
            guard ix >= 0, iy >= 0, ix < width, iy < height else { return }
            next[iy * width + ix] = simd_min(next[iy * width + ix] + shade, SIMD3(repeating: 1.1))
        }
        let loud = min(1, levels.max()! + 0.05)
        for x in 0..<width {
            let place = Float(x) / Float(width), value = wave[Int(place * Float(wave.count - 1))] * loud * tall * 0.42
            light(Float(x), tall / 2 + value, color(place + time * 0.11) * 0.75 * loud)
            light(Float(x), tall / 2 - value, color(place + 0.5 - time * 0.07) * 0.75 * loud)
        }
        // Small knots of light that swell with the bass.
        let count = max(1, Int(Float(width) / tall / 3))
        for knot in 0..<count {
            let home = (Float(knot) + 0.5) / Float(count) * Float(width) + sin(time * 0.6 + Float(knot) * 2) * tall * 0.8
            for step in 0..<90 {
                let turn = Float(step) / 90 * 2 * .pi, reach = tall * (0.10 + 0.38 * bass)
                let x = home + cos(turn * 3 + time * 2) * reach * 1.7, y = tall / 2 + sin(turn * 2 - time * 1.5 + Float(knot)) * reach
                light(x, y, color(Float(step) / 90 + time * 0.2 + Float(knot) * 0.2) * bass * 0.8)
            }
        }
        trail = next
        for index in trail.indices { put(index, trail[index]) }
    }

    // MARK: Battery

    private func battery() {
        let loud = min(1, levels.reduce(0, +) / Float(levels.count) * 1.6)
        for index in rings.indices {
            let (far, angle) = rings[index]
            let petals = cos(angle * 5 + time * 0.9 + sin(far * 5 - time * 1.4) * 2.2)
            let waves = sin(far * (9 - bass * 3) - time * 3.2)
            let value = max(0, petals * 0.55 + waves * 0.65)
            let core = max(0, 1 - far * 3.2) * bass
            put(index, color(far * 0.45 - time * 0.12 + petals * 0.06) * (value * value * (0.10 + loud * 1.5)) + SIMD3(repeating: core * core))
        }
    }
}
