import AVFoundation
import MediaToolbox
import SwiftUI

/// What the sound is doing right now, shared between the screen and the audio thread. Plain numbers in fixed memory:
/// reading one a moment late does no harm, and waiting for a lock on the audio thread would.
final class SoundState: @unchecked Sendable {
    static let window = 1024
    let numbers = UnsafeMutablePointer<Float>.allocate(capacity: 5)
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: SoundState.window)
    private let place = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    init() {
        numbers.initialize(repeating: 0, count: 5)
        ring.initialize(repeating: 0, count: Self.window)
        place.initialize(to: 0)
    }

    var effect: Int { get { Int(numbers[0]) } set { numbers[0] = Float(newValue) } }
    var quietVocals: Bool { get { numbers[1] > 0 } set { numbers[1] = newValue ? 1 : 0 } }
    var bass: Float { get { numbers[2] } set { numbers[2] = newValue } }
    var middle: Float { get { numbers[3] } set { numbers[3] = newValue } }
    var treble: Float { get { numbers[4] } set { numbers[4] = newValue } }

    func add(_ x: Float) { ring[place.pointee] = x; place.pointee = (place.pointee + 1) % Self.window }
    /// The latest stretch of sound, oldest first, starting where the wave rises through zero so that pictures of it hold still.
    func wave(_ count: Int) -> [Float] {
        let end = place.pointee, all = (0..<Self.window).map { ring[(end + $0) % Self.window] }
        let from = (1..<(Self.window - count)).first { all[$0 - 1] <= 0 && all[$0] > 0 } ?? 0
        return Array(all[from..<(from + count)])
    }
}

/// Changes how songs sound, and lets Visuals see them.
@MainActor @Observable
final class SoundLab {
    static let shared = SoundLab()
    enum Effect: Int, CaseIterable, Identifiable {
        case off, slow, fast, around, bass, nextDoor, radio
        var id: Int { rawValue }
        var title: String { ["Normal", "Slowed + reverb", "Sped up", "8D", "Bass boost", "Next door", "Old radio"][rawValue] }
        var line: String {
            ["The song as it was made", "Late-night drive", "Nightcore style", "Moves around your head. Use headphones", "For good speakers", "A party through the wall", "Straight out of 1940"][rawValue]
        }
    }

    private(set) var effect = Effect.off
    private(set) var quietVocals = false
    /// The song that is playing can't be changed until all of it is on the phone.
    private(set) var waiting = false
    private(set) var problem: String?
    @ObservationIgnored nonisolated let state = SoundState()
    @ObservationIgnored private var listeners = 0
    @ObservationIgnored private var job: Task<Void, Never>?

    func set(_ e: Effect) {
        effect = e
        state.effect = e.rawValue
        MusicPlayer.shared.rate = e == .slow ? 0.84 : e == .fast ? 1.24 : 1
        update()
    }
    func set(quietVocals on: Bool) { quietVocals = on; state.quietVocals = on; update() }
    /// Visuals need the sound even when nothing is changed.
    func listen(_ on: Bool) { listeners += on ? 1 : -1; update() }

    private func update() {
        let wanted = effect != .off || quietVocals || listeners > 0, music = MusicPlayer.shared
        guard wanted != (job != nil) else { return }
        guard wanted else {
            job?.cancel()
            job = nil
            waiting = false
            problem = nil
            music.soundTap = nil
            music.soundChanged()
            return
        }
        let state = state
        music.soundTap = { SoundTap.make(state) }
        music.soundChanged()
        job = Task { await keepUp() }
    }

    /// Fetches this song and the next one whole, because iOS can't hand over the sound of songs that stream.
    private func keepUp() async {
        var failed = Set<String>()
        while !Task.isCancelled {
            let music = MusicPlayer.shared
            music.useFiles()
            waiting = music.song != nil && !music.tapOn
            problem = music.song.map { failed.contains($0.id) } == true && waiting ? "This song can only be played as it is." : nil
            if let want = [music.song, music.upNext].compactMap({ $0 }).first(where: { SongCache.shared.ready($0) == nil && !failed.contains($0.id) }) {
                do { _ = try await SongCache.shared.get(want) } catch { if !Task.isCancelled { failed.insert(want.id) } }
            } else { try? await Task.sleep(for: .seconds(1)) }
        }
    }
}

// MARK: On the audio thread

enum SoundTap {
    /// One for each song, holding its own filters.
    static func make(_ state: SoundState) -> MTAudioProcessingTap? {
        let desk = Unmanaged.passRetained(MixingDesk(state))
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: desk.toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<MixingDesk>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in Unmanaged<MixingDesk>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(format.pointee) },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                Unmanaged<MixingDesk>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().process(UnsafeMutableAudioBufferListPointer(buffers), framesOut.pointee)
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr else { desk.release(); return nil }
        return tap
    }
}

struct Biquad {
    enum Kind { case low, high, peak, lowShelf, highShelf }
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0, z1: Float = 0, z2: Float = 0

    /// The usual "audio EQ cookbook" sums.
    init(_ kind: Kind, _ hz: Double, _ rate: Double, gain: Double = 0, q: Double = 0.707) {
        let w = 2 * Double.pi * min(hz, rate * 0.45) / rate, c = cos(w), s = sin(w), alpha = s / (2 * q), a = pow(10, gain / 40), root = 2 * a.squareRoot() * alpha
        var n0 = 0.0, n1 = 0.0, n2 = 0.0, d0 = 1 + alpha, d1 = -2 * c, d2 = 1 - alpha
        let up = a + 1, down = a - 1
        switch kind {
        case .low: n1 = 1 - c; n0 = n1 / 2; n2 = n0
        case .high: n1 = -1 - c; n0 = -n1 / 2; n2 = n0
        case .peak: n0 = 1 + alpha * a; n1 = d1; n2 = 1 - alpha * a; d0 = 1 + alpha / a; d2 = 1 - alpha / a
        case .lowShelf, .highShelf:
            // The two shelves are mirror images.
            let m = kind == .lowShelf ? c : -c, way = kind == .lowShelf ? 1.0 : -1.0
            n0 = a * (up - down * m + root)
            n1 = 2 * a * way * (down - up * m)
            n2 = a * (up - down * m - root)
            d0 = up + down * m + root
            d1 = -2 * way * (down + up * m)
            d2 = up + down * m - root
        }
        b0 = Float(n0 / d0); b1 = Float(n1 / d0); b2 = Float(n2 / d0); a1 = Float(d1 / d0); a2 = Float(d2 / d0)
    }
    @inline(__always) mutating func run(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
    func carrying(_ old: Biquad) -> Biquad { var n = self; n.z1 = old.z1; n.z2 = old.z2; return n }
}

/// An echoing room: eight looping delays and two smearing ones.
struct Room {
    private struct Loop { var line: [Float]; var at = 0; var back: Float; var soft: Float = 0 }
    private var combs: [Loop], smears: [Loop]
    init(_ rate: Double, seconds: Double, spread: Int) {
        combs = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617].map { n in
            let size = Int(Double(n + spread) * rate / 44100)
            return Loop(line: .init(repeating: 0, count: size), back: Float(pow(10, -3 * Double(size) / (rate * seconds))))
        }
        smears = [556, 441].map { Loop(line: .init(repeating: 0, count: Int(Double($0 + spread) * rate / 44100)), back: 0.5) }
    }
    mutating func run(_ x: Float) -> Float {
        var out: Float = 0
        for i in combs.indices {
            let y = combs[i].line[combs[i].at]
            combs[i].soft = y * 0.7 + combs[i].soft * 0.3
            combs[i].line[combs[i].at] = x * 0.12 + combs[i].soft * combs[i].back
            combs[i].at = combs[i].at + 1 == combs[i].line.count ? 0 : combs[i].at + 1
            out += y
        }
        for i in smears.indices {
            let y = smears[i].line[smears[i].at]
            smears[i].line[smears[i].at] = out + y * smears[i].back
            smears[i].at = smears[i].at + 1 == smears[i].line.count ? 0 : smears[i].at + 1
            out = y - out * 0.5
        }
        return out
    }
}

/// Everything one song passes through. Only the audio thread touches it once it is running.
final class MixingDesk {
    private let state: SoundState
    private var rate = 44100.0, usable = false, effect = -1
    private var left: [Biquad] = [], right: [Biquad] = []
    private var voices: [Biquad] = [], roomL: Room?, roomR: Room?
    private var lows = Biquad(.low, 180, 44100), highs = Biquad(.high, 3000, 44100)
    private var turn = 0.0, delay = [Float](repeating: 0, count: 256), delayAt = 0
    private var earL = Biquad(.low, 20000, 44100), earR = Biquad(.low, 20000, 44100)

    init(_ state: SoundState) { self.state = state }

    func prepare(_ f: AudioStreamBasicDescription) {
        rate = f.mSampleRate
        usable = f.mFormatID == kAudioFormatLinearPCM && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 && f.mBitsPerChannel == 32
        lows = Biquad(.low, 180, rate)
        highs = Biquad(.high, 3000, rate)
        voices = [Biquad(.high, 160, rate)] + (0..<2).flatMap { _ in [Biquad(.low, 150, rate), Biquad(.low, 150, rate), Biquad(.high, 9000, rate)] }
        effect = -1
    }

    private func build(_ e: Int) {
        effect = e
        roomL = nil
        roomR = nil
        func room(_ seconds: Double) { roomL = Room(rate, seconds: seconds, spread: 0); roomR = Room(rate, seconds: seconds, spread: 23) }
        switch e {
        case 1: left = [Biquad(.highShelf, 5500, rate, gain: -4)]; room(3.2)
        case 2: left = [Biquad(.highShelf, 6000, rate, gain: 1.5)]
        case 3: left = []; room(1.6)
        case 4: left = [Biquad(.lowShelf, 95, rate, gain: 11)]
        case 5: left = [Biquad(.low, 330, rate), Biquad(.low, 420, rate)]; room(0.7)
        case 6: left = [Biquad(.high, 480, rate), Biquad(.low, 2700, rate), Biquad(.peak, 1500, rate, gain: 7, q: 1)]
        default: left = []
        }
        right = left
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, _ frames: CMItemCount) {
        guard usable, let first = buffers.first?.mData?.assumingMemoryBound(to: Float.self), frames > 0 else { return }
        let stereo = buffers.count > 1, second = stereo ? buffers[1].mData!.assumingMemoryBound(to: Float.self) : first
        let wanted = state.effect, quiet = state.quietVocals && stereo
        if wanted != effect { build(wanted) }
        let (dry, wet): (Float, Float) = switch wanted { case 1: (0.85, 0.34); case 2: (0.9, 0); case 3: (1.15, 0.1); case 4: (0.62, 0); case 5: (1.1, 0.3); case 6: (0.75, 0); default: (1, 0) }
        var bass: Float = 0, middle: Float = 0, treble: Float = 0

        for i in 0..<frames {
            var x = first[i], y = second[i]
            if quiet {
                // Lead vocals sit in the middle of a stereo mix: left minus right removes them. Bass and sparkle are kept from the original.
                let side = voices[0].run((x - y) * 0.95)
                x = side + voices[2].run(voices[1].run(x)) + voices[3].run(x) * 0.6
                y = side + voices[5].run(voices[4].run(y)) + voices[6].run(y) * 0.6
            }
            if wanted == 6 { x = (x + y) * 0.65; y = x }
            if wanted == 3 { (x, y) = around(x, y) }
            for k in left.indices { x = left[k].run(x); y = stereo ? right[k].run(y) : x }
            let send = (x + y) * 0.5
            x *= dry
            y *= dry
            if wet > 0 { x += (roomL?.run(send) ?? 0) * wet; y += (roomR?.run(send) ?? 0) * wet }
            if wanted != 0 || quiet { x = Self.gentle(x); y = Self.gentle(y) }
            first[i] = x
            if stereo { second[i] = y }

            let mono = (x + y) * 0.5, low = lows.run(mono), high = highs.run(mono)
            state.add(mono)
            bass += low * low
            treble += high * high
            let rest = mono - low - high
            middle += rest * rest
        }
        let n = Float(frames)
        state.bass = (bass / n).squareRoot()
        state.middle = (middle / n).squareRoot()
        state.treble = (treble / n).squareRoot()
    }

    /// Straight up to a point, then bending instead of clipping.
    @inline(__always) private static func gentle(_ x: Float) -> Float {
        let a = abs(x)
        return a < 0.7 ? x : (x < 0 ? -1 : 1) * (0.7 + 0.3 * tanhf((a - 0.7) / 0.3))
    }

    /// Carries the song in a circle round the head: louder and earlier at the near ear, duller at the far one.
    private func around(_ x: Float, _ y: Float) -> (Float, Float) {
        turn += 2 * .pi / 9 / rate
        if turn > 2 * .pi { turn -= 2 * .pi }
        let side = Float(sin(turn)), mono = (x + y) * 0.5, wide = (x - y) * 0.25
        delay[delayAt] = mono
        func heard(_ away: Float) -> Float { delay[(delayAt - Int(away * Float(rate) * 0.0006) + 256) & 255] }
        let far = max(0, side), near = max(0, -side)
        let l = heard(far) * (1 - far * 0.65), r = heard(near) * (1 - near * 0.65)
        delayAt = (delayAt + 1) & 255
        if delayAt == 0 {
            // Every few milliseconds is often enough to move the head's shadow.
            earL.retune(.low, 18000 - Double(far) * 15500, rate)
            earR.retune(.low, 18000 - Double(near) * 15500, rate)
        }
        return (earL.run(l + wide), earR.run(r - wide))
    }
}

extension Biquad {
    /// New settings, keeping what is passing through, so there is no click.
    mutating func retune(_ kind: Kind, _ hz: Double, _ rate: Double) {
        let new = Biquad(kind, hz, rate)
        self = new.carrying(self)
    }
}

// MARK: The sheet

struct SoundLabSheet: View {
    @State private var lab = SoundLab.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(SoundLab.Effect.allCases) { e in
                        Button { lab.set(e); if !MusicPlayer.shared.playing { MusicPlayer.shared.resume() } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) { Text(e.title).font(.headline); Text(e.line).font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                if lab.effect == e { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }.contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityAddTraits(lab.effect == e ? .isSelected : [])
                    }
                } footer: { if let problem = lab.problem { Text(problem) } else if lab.waiting { Text("Getting this song ready. The sound changes in a moment.") } }
                Section { Toggle("Quieter vocals", isOn: .init(get: { lab.quietVocals }, set: { lab.set(quietVocals: $0) })) } footer: { Text("Works with any sound above. Some songs keep more voice than others. AutoMix pauses while a song is slowed or sped up.") }
            }
            .navigationTitle("Sound lab").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }.presentationDetents([.medium, .large])
    }
}
