import Accelerate
import AVFoundation
import Observation

/// Blends one song into the next. Marquee's own server makes the whole transition as one piece of sound that starts on
/// untouched audio of the first song and ends on untouched audio of the second. This finds the exact spots where it fits
/// between the two songs, and builds the second half: the transition and the rest of the next song as one item.
@MainActor @Observable
final class AutoMix {
    static let shared = AutoMix()

    var on = UserDefaults.standard.object(forKey: "automix") as? Bool ?? true {
        didSet { UserDefaults.standard.set(on, forKey: "automix"); MusicPlayer.shared.mixChanged() }
    }

    enum State: Equatable { case idle, making, ready, plain }
    /// What the queue shows about the next change of song.
    private(set) var state = State.idle

    /// A transition that is ready to play. Times are in seconds.
    struct Mix {
        let from: Item, to: Item
        /// Where the first song hands over, on its own clock.
        let leave: Double
        /// When the next song comes in, counted from the start of the transition.
        let enter: Double
        /// Add this to a time in `asset` to get the place in the next song.
        let offset: Double
        /// From here on `asset` is the next song on its own.
        let clear: Double
        let asset: AVComposition
        /// The transition and the song after it. They overlap for a moment.
        let transition: CMPersistentTrackID, song: CMPersistentTrackID
    }

    /// Length of the crossfades at both joins. Both sides play the same sound at that point, so it can take its time, and it
    /// has to: iOS moves the volume in small steps, and much shorter than this they don't add up.
    static let join = 0.1

    @ObservationIgnored private(set) var mix: Mix?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var wanted = ""

    /// Gets the change from one song to the next ready. `file` is what is playing, if that is a file on this phone. A song that is
    /// `streamed` in converted pieces can't be compared with the mix, so there the server's own timing is used.
    func prepare(_ a: Item, _ b: Item?, file: URL?, streamed: Bool) {
        guard on, let b, a != b else { return clear() }
        let key = a.id + ">" + b.id
        guard key != wanted else { return }
        clear()
        wanted = key
        state = .making
        job = Task {
            // Skipping through songs shouldn't make the server work on every one.
            try? await Task.sleep(for: .seconds(3))
            do {
                let made = try await Self.make(a, b, file: file, streamed: streamed)
                guard !Task.isCancelled, wanted == key else { return }
                mix = made
                state = .ready
                NSLog("Marquee: mix ready, leaves at %.3f, next song from %.3f", made.leave, made.offset)
            } catch {
                guard !Task.isCancelled, wanted == key else { return }
                NSLog("Marquee: no mix: %@", String(describing: error))
                state = .plain
            }
        }
    }

    func clear() {
        job?.cancel()
        job = nil
        mix = nil
        wanted = ""
        state = .idle
    }

    // MARK: Making one

    private static var clips: [URL] = []
    private struct Meta: Decodable { var aFrom, bAt, bEnd, dur: Double }

    private static func make(_ a: Item, _ b: Item, file: URL?, streamed: Bool) async throws -> Mix {
        async let sung = voices(a)
        async let sings = voices(b)
        let (va, vb) = await (sung, sings)
        async let clip = transition(a, b, end: va?.end, start: vb?.start)
        let next = try await SongCache.shared.get(b)
        // A song that is playing from the original file has to be measured against that same file.
        var own = file
        if own == nil, !streamed { own = try await SongCache.shared.get(a) }
        let (sound, meta) = try await clip
        try Task.checkCancellation()
        let made = try await Joiner.join(sound, aFrom: meta.aFrom, bAt: meta.bAt, bEnd: meta.bEnd, first: own, next: next)
        return Mix(from: a, to: b, leave: made.leave, enter: meta.bAt, offset: made.offset, clear: made.clear, asset: made.asset, transition: made.transition, song: made.song)
    }

    /// Asks the server for the transition. The first time, it has to listen to both songs, which can take a minute.
    private static func transition(_ a: Item, _ b: Item, end: Double?, start: Double?) async throws -> (URL, Meta) {
        let values: [String: Any?] = ["from": a.id, "to": b.id, "av": end.map { String(format: "%.2f", $0) }, "bv": start.map { String(format: "%.2f", $0) }]
        guard let request = Jellyfin.shared.serviceRequest("/mixlive", values, timeout: 240) else { throw Problem("Sign in first.") }
        let (file, response) = try await SongCache.session.download(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, let text = http.value(forHTTPHeaderField: "X-Mix"),
              let meta = try? JSONDecoder().decode(Meta.self, from: Data(text.utf8)), meta.dur > 0 else {
            throw Problem("The server has no mix for these songs.")
        }
        let place = URL.temporaryDirectory.appending(path: "mix-\(UUID().uuidString).flac")
        try FileManager.default.moveItem(at: file, to: place)
        clips.append(place)
        while clips.count > 4 { try? FileManager.default.removeItem(at: clips.removeFirst()) }
        return (place, meta)
    }

    /// When the singing starts and ends, from timed lyrics, so the server never puts two voices on top of each other.
    private static func voices(_ song: Item) async -> (start: Double, end: Double)? {
        let lines = await Jellyfin.shared.lyrics(song).filter { $0.text.contains { $0.isLetter || $0.isNumber } }.compactMap(\.start).sorted()
        guard let first = lines.first, let last = lines.last, last > 0 else { return nil }
        let gaps = zip(lines.dropFirst(), lines).map { $0 - $1 }.filter { $0 > 0 && $0 < 10 }.sorted()
        return (first, last + min(5, gaps.isEmpty ? 3 : gaps[gaps.count / 2]))
    }
}

/// Whole copies of the song that is playing and the next one, thrown away as the queue moves on.
@MainActor
final class SongCache {
    static let shared = SongCache()
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.allowsConstrainedNetworkAccess = false // Low Data Mode: no mixing
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 240
        return URLSession(configuration: c)
    }()

    private let folder = URL.cachesDirectory.appending(path: "Songs", directoryHint: .isDirectory)
    private var files: [(id: String, url: URL)] = []
    private var jobs: [String: Task<URL, any Error>] = [:]

    private init() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Transitions left behind by an earlier run.
        for old in (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("mix-") {
            try? FileManager.default.removeItem(at: old)
        }
    }

    func ready(_ song: Item) -> URL? {
        if let saved = Downloads.shared.file(song) { return saved }
        guard let url = files.first(where: { $0.id == song.id })?.url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func get(_ song: Item) async throws -> URL {
        if let url = ready(song) { return url }
        if let job = jobs[song.id] { return try await job.value }
        let job = Task { try await fetch(song) }
        jobs[song.id] = job
        defer { jobs[song.id] = nil }
        let url = try await job.value
        files.removeAll { $0.id == song.id }
        files.append((song.id, url))
        // A file that is still playing stays readable after it is deleted.
        while files.count > 5 { try? FileManager.default.removeItem(at: files.removeFirst().url) }
        return url
    }

    private func fetch(_ song: Item) async throws -> URL {
        for attempt in 0..<SongFile.tries {
            guard let request = SongFile.request(song, attempt: attempt) else { break }
            let (file, response) = try await Self.session.download(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let kind = SongFile.kind(file) else { continue }
            let place = folder.appending(path: UUID().uuidString + "." + kind)
            try FileManager.default.moveItem(at: file, to: place)
            if await SongFile.whole(place, song) { return place }
            try? FileManager.default.removeItem(at: place)
        }
        throw Problem("Couldn't get the whole song.")
    }
}

// MARK: Fitting the pieces together

enum Joiner {
    static let rate = 44_100.0

    struct Joined {
        let asset: AVComposition
        let leave: Double, offset: Double, clear: Double
        let transition: CMPersistentTrackID, song: CMPersistentTrackID
    }

    /// Server and phone can disagree by a few hundredths of a second about where a compressed song begins, which is enough to hear a
    /// stumble in the beat. So both joins are found by comparing the sound itself. If it doesn't match, there is no mix.
    static func join(_ clip: URL, aFrom: Double, bAt: Double, bEnd: Double, first: URL?, next: URL) async throws -> Joined {
        let sound = SongFile.asset(clip), song = SongFile.asset(next)
        guard let soundTrack = try await sound.loadTracks(withMediaType: .audio).first, let songTrack = try await song.loadTracks(withMediaType: .audio).first else { throw Problem("No sound in a mix.") }
        let length = try await sound.load(.duration).seconds, songLength = try await song.load(.duration).seconds
        guard aFrom > 1, length > 4, bAt < length - 1 else { throw Problem("That mix is too short.") }

        var leave = snap(aFrom)
        if let first {
            let asset = SongFile.asset(first)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Problem("No sound in the song.") }
            let shift = try find(samples(sound, soundTrack, from: 0, length: 0.8), in: samples(asset, track, from: leave - 0.3, length: 1.4))
            leave = snap(leave - 0.3 + shift)
        }
        // The last second of the transition is the next song, untouched.
        let probe = snap(length - 1.2)
        let guess = snap(bEnd - 1.2)
        guard guess > 0.3, guess + 2 < songLength else { throw Problem("That mix ends too close to the end.") }
        let shift = try find(samples(sound, soundTrack, from: probe, length: 0.8), in: samples(song, songTrack, from: guess - 0.3, length: 1.4))
        let offset = snap(guess - 0.3 + shift - probe)
        let clear = snap(length - 0.4)

        let made = AVMutableComposition()
        guard let one = made.addMutableTrack(withMediaType: .audio, preferredTrackID: 1), let two = made.addMutableTrack(withMediaType: .audio, preferredTrackID: 2) else { throw Problem("Couldn't build a mix.") }
        try one.insertTimeRange(CMTimeRange(start: .zero, end: time(clear + AutoMix.join)), of: soundTrack, at: .zero)
        // Compressed sound starts a little wrong when it is opened halfway, so the song starts early, silent.
        let early = max(0, clear + offset - 0.3) - offset
        try two.insertTimeRange(CMTimeRange(start: time(early + offset), end: time(songLength)), of: songTrack, at: time(early))
        return Joined(asset: made.copy() as? AVComposition ?? made, leave: leave, offset: offset, clear: clear, transition: one.trackID, song: two.trackID)
    }

    /// Whole samples, so that joined pieces never sit half a sample apart.
    static func time(_ seconds: Double) -> CMTime { CMTime(value: CMTimeValue((seconds * rate).rounded()), timescale: 44_100) }
    static func snap(_ seconds: Double) -> Double { (seconds * rate).rounded() / rate }

    /// The volume curves for a transition: in at the start, and over to the song itself at the end.
    static func curves(_ mix: AutoMix.Mix) -> [AVMutableAudioMixInputParameters] {
        let one = AVMutableAudioMixInputParameters(), two = AVMutableAudioMixInputParameters()
        one.trackID = mix.transition
        two.trackID = mix.song
        one.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: .zero, duration: time(AutoMix.join)))
        let end = CMTimeRange(start: time(mix.clear), duration: time(AutoMix.join))
        one.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: end)
        two.setVolume(0, at: .zero)
        two.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: end)
        return [one, two]
    }

    /// Compressed sound comes out wrong for a moment when it is opened halfway, so reading starts early. `collect` drops the extra.
    static func range(_ from: Double, _ length: Double) -> CMTimeRange {
        CMTimeRange(start: time(max(0, from - 0.3)), end: time(from + length))
    }

    /// A piece of sound as single numbers, both channels added together.
    static func samples(_ asset: AVAsset, _ track: AVAssetTrack, from: Double, length: Double) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range(from, length)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Problem("Couldn't read a song.") }
        let out = collect(output, from: from, length: length)
        if reader.status == .failed { throw reader.error ?? Problem("Couldn't read a song.") }
        return out
    }

    static func collect(_ output: AVAssetReaderOutput, from: Double, length: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int(length * rate))
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            // Placed by its own time stamp: a reader may start a little before what was asked for.
            let at = Int(((CMSampleBufferGetPresentationTimeStamp(buffer).seconds - from) * rate).rounded())
            var piece = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            let bytes = piece.count * 4
            piece.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
            for (i, value) in piece.enumerated() where out.indices.contains(at + i) { out[at + i] = value }
        }
        return out
    }

    /// Where `piece` starts inside `whole`, in seconds, to a fraction of a sample's worth of doubt.
    static func find(_ piece: [Float], in whole: [Float]) throws -> Double {
        let n = piece.count, lags = whole.count - n + 1
        guard n > 1000, lags > 1 else { throw Problem("Too little sound to compare.") }
        var match = [Float](repeating: 0, count: lags)
        vDSP_conv(whole, 1, piece, 1, &match, 1, vDSP_Length(lags), vDSP_Length(n))
        let own = Double(vDSP.sumOfSquares(piece))
        guard own / Double(n) > 1e-7 else { return Double(lags - 1) / 2 / rate } // silence fits anywhere
        var energy = Double(vDSP.sumOfSquares(whole[0..<n])), best = -1.0, at = 0
        for lag in 0..<lags {
            if lag > 0 { energy += Double(whole[lag + n - 1] * whole[lag + n - 1] - whole[lag - 1] * whole[lag - 1]) }
            let score = energy > 1e-9 ? Double(match[lag]) / (own * energy).squareRoot() : 0
            if score > best { best = score; at = lag }
        }
        NSLog("Marquee: join matches %.3f at %d of %d", best, at, lags)
        guard best > 0.85 else { throw Problem("The mix doesn't line up with the song.") }
        return Double(at) / rate
    }
}
