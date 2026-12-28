#if DEBUG
import Accelerate
import AVFoundation

/// Checks both joins of a mix without needing speakers: plays the song and the transition into a buffer exactly as the player
/// would, and compares that with the untouched songs. Only in simulator builds.
enum MixCheck {
    @MainActor static func run(_ a: Item, _ b: Item) async {
        do {
            while AutoMix.shared.mix == nil, AutoMix.shared.state != .plain { try await Task.sleep(for: .milliseconds(300)) }
            guard let mix = AutoMix.shared.mix else { return NSLog("MIXCHECK no mix") }
            let first = SongFile.asset(try await SongCache.shared.get(a)), second = SongFile.asset(try await SongCache.shared.get(b))
            let one = try await first.loadTracks(withMediaType: .audio)[0], two = try await second.loadTracks(withMediaType: .audio)[0]

            let whole = AVMutableComposition()
            var curves: [AVMutableAudioMixInputParameters] = []
            func add(_ track: AVAssetTrack, _ range: CMTimeRange, at start: Double) throws -> AVMutableAudioMixInputParameters {
                let t = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
                try t.insertTimeRange(range, of: track, at: Joiner.time(start))
                let c = AVMutableAudioMixInputParameters(track: t)
                curves.append(c)
                return c
            }
            let join = Joiner.time(AutoMix.join)
            let out = try add(one, CMTimeRange(start: .zero, duration: Joiner.time(mix.leave + AutoMix.join)), at: 0)
            out.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: Joiner.time(mix.leave), duration: join))
            let parts = try await mix.asset.loadTracks(withMediaType: .audio)
            let clip = parts.first { $0.trackID == mix.transition }!, rest = parts.first { $0.trackID == mix.song }!
            let middle = try add(clip, CMTimeRange(start: .zero, duration: Joiner.time(mix.clear + AutoMix.join)), at: mix.leave)
            middle.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: Joiner.time(mix.leave), duration: join))
            middle.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: Joiner.time(mix.leave + mix.clear), duration: join))
            let end = try add(rest, CMTimeRange(start: Joiner.time(mix.clear), duration: Joiner.time(4)), at: mix.leave + mix.clear)
            end.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: Joiner.time(mix.leave + mix.clear), duration: join))

            for (name, asset, track, at, place) in [("into the mix", first, one, mix.leave, mix.leave), ("out of the mix", second, two, mix.leave + mix.clear, mix.clear + mix.offset)] {
                let from = Joiner.snap(place - 0.2), wide = try Joiner.samples(asset, track, from: from - 0.05, length: 0.5)
                let played = try mixed(whole, curves, from: Joiner.snap(at - 0.2), length: 0.4)
                let lag = Int((try Joiner.find(played, in: wide) * Joiner.rate).rounded()), real = Array(wide[lag..<(lag + played.count)])
                let step = Int(0.01 * Joiner.rate)
                let steps = stride(from: 0, to: played.count - step, by: step).map { i -> String in
                    let p = Array(played[i..<(i + step)]), r = Array(real[i..<(i + step)])
                    return String(format: "%.2f", vDSP.rootMeanSquare(vDSP.subtract(p, r)) / max(vDSP.rootMeanSquare(real), 1e-6))
                }
                NSLog("MIXCHECK %@: %d samples off, every 10 ms: %@", name, lag - Int((0.05 * Joiner.rate).rounded()), steps.joined(separator: " "))
                let difference = vDSP.rootMeanSquare(vDSP.subtract(played, real)), level = vDSP.rootMeanSquare(real)
                NSLog("MIXCHECK %@: difference %.4f of the sound, %@", name, difference / max(level, 1e-6), difference < level * 0.15 ? "PASS" : "FAIL")
            }
        } catch { NSLog("MIXCHECK FAIL %@", String(describing: error)) }
    }

    private static func mixed(_ asset: AVAsset, _ curves: [AVMutableAudioMixInputParameters], from: Double, length: Double) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: Joiner.time(from), duration: Joiner.time(length))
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
