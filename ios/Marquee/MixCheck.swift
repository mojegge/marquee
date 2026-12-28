#if DEBUG
import Accelerate
import AVFoundation

/// Checks both joins of a mix without needing speakers: plays the song and the transition into a buffer the way the player
/// would, and compares that with the untouched songs. Only in simulator builds.
enum MixCheck {
    @MainActor static func run(_ a: Item, _ b: Item) async {
        do {
            while AutoMix.shared.mix == nil, AutoMix.shared.state != .plain { try await Task.sleep(for: .milliseconds(300)) }
            guard let mix = AutoMix.shared.mix else { return NSLog("MIXCHECK FAIL no mix") }
            let first = SongFile.asset(try await SongCache.shared.get(a)), second = SongFile.asset(try await SongCache.shared.get(b))
            let one = try await first.loadTracks(withMediaType: .audio)[0], two = try await second.loadTracks(withMediaType: .audio)[0]

            // Into the mix: the song going down on one player while the transition comes up on the other.
            let around = 0.3, from = Joiner.snap(mix.leave - around), length = 2 * around + AutoMix.join
            let real = try Joiner.samples(first, one, from: from, length: length)
            for join in [0.02, 0.05, AutoMix.join, 0.25] {
                let down = AVMutableAudioMixInputParameters(track: one)
                down.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: Joiner.time(mix.leave), duration: Joiner.time(join)))
                let up = AVMutableAudioMixInputParameters()
                up.trackID = mix.transition
                up.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: .zero, duration: Joiner.time(join)))
                let leaving = try mixed(first, [down], from: from, length: length)
                let coming = [Float](repeating: 0, count: Int((around * Joiner.rate).rounded())) + (try mixed(mix.asset, [up], from: 0, length: length - around))
                let count = min(leaving.count, coming.count, real.count)
                let sum = vDSP.add(leaving[0..<count], coming[0..<count])
                NSLog("MIXCHECK gains %.2f: down %@ / up %@", join, gains(Array(leaving[0..<count]), real, around), gains(Array(coming[0..<count]), real, around))
                verdict("into the mix, \(join) s", sum, Array(real[0..<count]), counts: join == AutoMix.join)
            }

            // Out of the mix: the transition and the song itself, in one item.
            let start = Joiner.snap(mix.clear - 0.3)
            verdict("out of the mix", try mixed(mix.asset, Joiner.curves(mix), from: start, length: 0.6),
                    try Joiner.samples(second, two, from: start + mix.offset, length: 0.6), counts: true)
        } catch { NSLog("MIXCHECK FAIL %@", String(describing: error)) }
    }

    private static func verdict(_ name: String, _ played: [Float], _ real: [Float], counts: Bool) {
        let level = max(vDSP.rootMeanSquare(real), 1e-6), step = Int(0.01 * Joiner.rate)
        let away = stride(from: 0, to: min(played.count, real.count) - step, by: step).map {
            vDSP.rootMeanSquare(vDSP.subtract(Array(played[$0..<($0 + step)]), Array(real[$0..<($0 + step)]))) / level
        }
        let worst = away.max() ?? 9
        if counts { NSLog("MIXCHECK %@, every 10 ms: %@", name, away.map { String(format: "%.2f", $0) }.joined(separator: " ")) }
        NSLog("MIXCHECK %@: worst 10 ms is %.3f of the sound away, %@", name, worst, worst < 0.1 ? "PASS" : counts ? "FAIL" : "not good")
    }

    /// How loud each 10 ms is compared with the untouched song, around the join.
    private static func gains(_ part: [Float], _ real: [Float], _ at: Double) -> String {
        let step = Int(0.01 * Joiner.rate), first = Int((at * Joiner.rate).rounded()) - step * 3
        return (0..<32).compactMap { n in
            let i = first + n * step
            guard i + step <= min(part.count, real.count) else { return nil }
            let r = Array(real[i..<(i + step)])
            return String(format: "%.2f", vDSP.dot(Array(part[i..<(i + step)]), r) / max(vDSP.sumOfSquares(r), 1e-9))
        }.joined(separator: " ")
    }

    private static func mixed(_ asset: AVAsset, _ curves: [AVMutableAudioMixInputParameters], from: Double, length: Double) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = Joiner.range(from, length)
        let output = AVAssetReaderAudioMixOutput(audioTracks: asset.tracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Joiner.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        let mix = AVMutableAudioMix()
        mix.inputParameters = curves
        output.audioMix = mix
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Problem("Couldn't read the mix.") }
        return Joiner.collect(output, from: from, length: length)
    }
}
#endif
