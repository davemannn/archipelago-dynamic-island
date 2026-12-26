// Listens to what the Mac is playing, so the live lines can follow the song. Only a few loudness
// numbers leave this file. The sound itself is never kept, saved or sent anywhere.
import AppKit
import CoreAudio

/// How loud each part of the song is right now, from 0 to 1.
struct Sound {
    var low = 0.0, mid = 0.0, high = 0.0
    var isKick = false           // a bass drum just hit
    var isSnare = false          // or something brighter
    var picture = SoundPicture()
    var all: Double { max(low, mid, high) }
    /// Spread over any number of lines, from bass to treble.
    func band(_ index: Int) -> Double { [low, mid, high][index % 3] }
}

/// Splits sound into bass, middle and treble, and finds the beats in it.
struct BeatFinder {
    private var rate: Double
    private var lowA = 0.0, lowB = 0.0, midA = 0.0, highA = 0.0       // filters
    private var sums = [0.0, 0.0, 0.0], count = 0
    private var peaks = [0.0, 0.0, 0.0], levels = [0.0, 0.0, 0.0], before = [0.0, 0.0, 0.0]
    private var rises = [0.0, 0.0, 0.0], sinceHit = [1.0, 1.0, 1.0]
    private(set) var heard = false                                  // anything but silence, in the last piece
    private let step: Int

    init(rate: Double) {
        self.rate = rate
        step = max(256, Int(rate / 40))
    }

    private func pull(_ frequency: Double) -> Double { 1 - exp(-2 * .pi * frequency / rate) }

    /// Takes samples and returns a reading about 40 times a second of sound.
    mutating func add(_ samples: UnsafePointer<Float>, count total: Int, stride: Int) -> Sound? {
        let low = pull(140), mid = pull(350), high = pull(2500)
        var result: Sound?
        for index in 0..<total {
            let x = Double(samples[index * stride])
            lowA += low * (x - lowA)
            lowB += low * (lowA - lowB)
            midA += mid * (x - midA)
            highA += high * (x - highA)
            let bands = (lowB, highA - midA, x - highA)
            sums[0] += bands.0 * bands.0
            sums[1] += bands.1 * bands.1
            sums[2] += bands.2 * bands.2
            count += 1
            if count == step {
                let reading = measure()
                // Two in one go: a beat in the first must not get lost.
                result = Sound(low: reading.low, mid: reading.mid, high: reading.high,
                               isKick: reading.isKick || result?.isKick == true, isSnare: reading.isSnare || result?.isSnare == true)
            }
        }
        return result
    }

    private mutating func measure() -> Sound {
        let time = Double(step) / rate
        var hits = [false, false, false]
        heard = false
        for band in 0..<3 {
            let loud = (sums[band] / Double(count)).squareRoot()
            sums[band] = 0
            if loud > 0.00002 { heard = true }
            // Against the loudest of the last seconds, so quiet songs move the lines as well.
            peaks[band] = max(loud, peaks[band] * exp(-time / 7), 0.0004)
            let now = pow(loud / peaks[band], 1.3)
            // Up at once, down gently.
            levels[band] = max(now, levels[band] * exp(-time / 0.16))
            // A beat rises much faster than this song usually does.
            let rise = max(0, now - before[band])
            sinceHit[band] += time
            if rise > 0.16, rise > rises[band] * 2.6, now > 0.4, sinceHit[band] > 0.2 {
                hits[band] = true
                sinceHit[band] = 0
            }
            rises[band] += (rise - rises[band]) * min(1, time / 1.5)
            before[band] = now
        }
        count = 0
        return Sound(low: levels[0], mid: levels[1], high: levels[2], isKick: hits[0], isSnare: hits[1] || hits[2])
    }
}

/// The connection to macOS. Everything here runs on its own queue.
private final class Ear {
    private let queue = DispatchQueue(label: "io.github.davemannn.archipelago.ear", qos: .userInteractive)
    private var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown)
    private var reader: AudioDeviceIOProcID?
    private var finder = BeatFinder(rate: 48_000)
    private var spectrum: SpectrumReader?
    private var lastSent = 0.0
    private var waiting = Sound()

    /// Calls `heard` on the main queue, about 30 times a second while there is sound.
    func start(_ heard: @escaping @MainActor (Sound) -> Void) {
        queue.async { [self] in
            close()
            guard #available(macOS 14.2, *) else { return }
            let all = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            all.name = Beat.deviceName
            all.isPrivate = true
            all.muteBehavior = .unmuted
            guard let output = SoundOutput.currentUID, AudioHardwareCreateProcessTap(all, &tap) == noErr else { return }
            let parts: [String: Any] = [
                kAudioAggregateDeviceNameKey: Beat.deviceName,
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,             // no other app sees it
                kAudioAggregateDeviceMainSubDeviceKey: output,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: all.uuid.uuidString,
                                                   kAudioSubTapDriftCompensationKey: true] as [String: Any]],
            ]
            guard AudioHardwareCreateAggregateDevice(parts as CFDictionary, &device) == noErr else { return close() }
            var rate = 48_000.0, size = UInt32(MemoryLayout<Double>.size)
            var place = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(device, &place, 0, nil, &size, &rate)
            finder = BeatFinder(rate: rate > 0 ? rate : 48_000)
            spectrum = SpectrumReader(rate: rate > 0 ? rate : 48_000)
            let made = AudioDeviceCreateIOProcIDWithBlock(&reader, device, queue) { [weak self] _, input, _, _, _ in
                self?.read(input, heard)
            }
            if made != noErr || AudioDeviceStart(device, reader) != noErr { close() }
        }
    }

    func stop() { queue.async { [self] in close() } }

    private func read(_ input: UnsafePointer<AudioBufferList>, _ heard: @escaping @MainActor (Sound) -> Void) {
        // The tap comes last, after any input the output device has of its own.
        guard let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last,
              let samples = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mNumberChannels > 0 else { return }
        let channels = Int(buffer.mNumberChannels)
        let count = Int(buffer.mDataByteSize) / 4 / channels
        spectrum?.add(samples, count: count, stride: channels)
        guard let sound = finder.add(samples, count: count, stride: channels), finder.heard else { return }
        waiting = Sound(low: sound.low, mid: sound.mid, high: sound.high,
                        isKick: sound.isKick || waiting.isKick, isSnare: sound.isSnare || waiting.isSnare)
        let now = CACurrentMediaTime()
        guard now - lastSent > 0.03 else { return }
        lastSent = now
        var ready = waiting
        if let picture = spectrum?.read() { ready.picture = picture }
        waiting = Sound()
        DispatchQueue.main.async { [ready] in MainActor.assumeIsolated { heard(ready) } }
    }

    private func close() {
        if device != kAudioObjectUnknown {
            if let reader {
                AudioDeviceStop(device, reader)
                AudioDeviceDestroyIOProcID(device, reader)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if #available(macOS 14.2, *), tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        spectrum?.close()
        spectrum = nil
        reader = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }
}

/// Listens only while something shows the beat and music is playing.
@MainActor
final class Beat {
    static let shared = Beat()
    nonisolated static let deviceName = "Archipelago live lines"
    static var isPossible: Bool { if #available(macOS 14.2, *) { return true } else { return false } }

    private let ear = Ear()
    private var listeners: [ObjectIdentifier: (Sound) -> Void] = [:]
    private var isOn = false
    private var watches = false
    private(set) var lastHeard = 0.0

    func add(_ owner: AnyObject, _ heard: @escaping (Sound) -> Void) {
        listeners[ObjectIdentifier(owner)] = heard
        if !watches {
            watches = true
            // It is tied to one output device, so it starts again with the next.
            SoundOutput.watch { [weak self] in if let self, self.isOn { self.listen() } }
        }
        if !isOn { listen() }
    }

    func remove(_ owner: AnyObject) {
        listeners[ObjectIdentifier(owner)] = nil
        // The Touch Bar's contents get replaced often, so give the next ones a moment to arrive.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.isOn, self.listeners.isEmpty else { return }
            self.isOn = false
            self.ear.stop()
        }
    }

    private func listen() {
        isOn = true
        ear.start { [weak self] sound in
            guard let self, self.isOn else { return }
            self.lastHeard = CACurrentMediaTime()
            self.listeners.values.forEach { $0(sound) }
        }
    }
}
