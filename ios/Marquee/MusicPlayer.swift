import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// Plays the queue, keeps going in the background, and answers the lock screen and headphone buttons.
@MainActor @Observable
final class MusicPlayer {
    static let shared = MusicPlayer()
    enum Repeat { case off, all, one }

    private(set) var queue: [Item] = []
    private(set) var index = 0
    private(set) var playing = false
    private(set) var time = 0.0
    private(set) var shuffled = false
    private(set) var repeats = Repeat.off
    var problem: String?

    var song: Item? { queue.indices.contains(index) ? queue[index] : nil }
    var length: Double {
        let known = song?.seconds ?? 0
        if known > 0 { return known }
        let d = player.currentItem?.duration.seconds ?? 0
        return d.isFinite ? d : 0
    }

    /// Replaced by a new one at every mix, so never hold on to it.
    @ObservationIgnored private(set) var player = AVQueuePlayer()
    /// Playground can listen to or change the sound of each song here. Doesn't work on songs that stream in pieces.
    @ObservationIgnored var soundTap: (() -> MTAudioProcessingTap?)?
    /// Anything but 1 switches mixing off.
    var rate: Float = 1 {
        didSet {
            guard rate != oldValue else { return }
            player.defaultRate = rate
            if player.rate != 0 { player.rate = rate }
            mixChanged()
        }
    }
    /// The order before shuffling.
    @ObservationIgnored private var original: [Item] = []
    /// The next song, already loading so there is no gap.
    @ObservationIgnored private var upcoming: (item: AVPlayerItem, index: Int)?
    /// Set while a transition and the song after it are playing as one. `entered` once the next song has come in.
    @ObservationIgnored private var blend: (mix: AutoMix.Mix, entered: Bool)?
    /// The second player, waiting to start at the exact moment this one reaches the mix.
    @ObservationIgnored private var armed: (mix: AutoMix.Mix, player: AVQueuePlayer, item: AVPlayerItem, ready: Bool)?
    @ObservationIgnored private var clock: Any?
    /// Rings at the moment of the change.
    @ObservationIgnored private var bell: Any?
    @ObservationIgnored private var current: AVPlayerItem?
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []
    @ObservationIgnored private var failure: NSKeyValueObservation?
    @ObservationIgnored private var art: (id: String, image: UIImage)?
    /// This song is already on its second way of loading.
    @ObservationIgnored private var retried = false
    /// How often a song from Marquee's own service has failed. It comes back within seconds after a restart, so it gets more time.
    @ObservationIgnored private var fails = 0
    @ObservationIgnored private var again: Task<Void, Never>?
    @ObservationIgnored private var reported = 0.0
    @ObservationIgnored private var remoteOn = false

    private init() {
        watch()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            // Carry on after a phone call.
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue,
                  let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume) else { return }
            MainActor.assumeIsolated { if MusicPlayer.shared.remoteOn { MusicPlayer.shared.resume() } }
        }
    }

    /// Follows the player that is in use now.
    private func watch() {
        watchers = [
            player.observe(\.timeControlStatus) { _, _ in Task { @MainActor in MusicPlayer.shared.statusChanged() } },
            player.observe(\.currentItem) { _, _ in Task { @MainActor in MusicPlayer.shared.itemChanged() } },
        ]
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { t in
            MainActor.assumeIsolated { MusicPlayer.shared.tick(t.seconds) }
        }
    }

    // MARK: Controls

    func play(_ songs: [Item], at start: Int = 0, shuffle: Bool = false) {
        let first = songs.indices.contains(start) ? songs[start] : nil
        let songs = Jellyfin.shared.allowed(songs)
        guard !songs.isEmpty else { problem = "No songs available"; return }
        report("/Stopped")
        original = songs
        shuffled = shuffle
        if shuffle {
            queue = songs.shuffled()
            index = 0
        } else {
            queue = songs
            index = first.flatMap { songs.firstIndex(of: $0) } ?? 0
        }
        begin()
    }

    func toggle() { playing ? pause() : resume() }
    func pause() {
        disarm()
        player.pause()
        if again != nil { giveUp(); statusChanged() }
    }
    func resume() {
        guard song != nil else { return }
        if player.currentItem == nil || player.currentItem?.status == .failed { begin(at: time); return }
        try? AVAudioSession.sharedInstance().setActive(true)
        remote(on: true)
        player.play()
    }

    func next() {
        guard let n = following(automatic: false) else { pause(); return }
        jump(to: n)
    }
    func previous() {
        if time > 4 || index == 0 { seek(to: 0) } else { jump(to: index - 1) }
    }
    func jump(to n: Int) {
        guard queue.indices.contains(n) else { return }
        report("/Stopped")
        index = n
        begin()
    }
    func seek(to seconds: Double) {
        disarm()
        time = seconds
        if again != nil { return } // the next try starts there
        var place = seconds
        if let blend {
            place = seconds - blend.mix.offset
            // Before the next song is on its own there is only the transition, so go back to the plain song.
            guard blend.entered, place >= blend.mix.clear else { return begin(at: seconds) }
        }
        player.seek(to: CMTime(seconds: place, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in MusicPlayer.shared.showOnLockScreen(); MusicPlayer.shared.report("/Progress") }
        }
    }

    func toggleShuffle() {
        guard let song else { return }
        shuffled.toggle()
        queue = shuffled ? [song] + original.filter { $0 != song }.shuffled() : original
        index = queue.firstIndex(of: song) ?? 0
        queueChanged()
    }
    func cycleRepeat() {
        repeats = repeats == .off ? .all : repeats == .all ? .one : .off
        queueChanged()
    }

    func playNext(_ song: Item) { insert(song, at: index + 1) }
    func addToQueue(_ song: Item) { insert(song, at: queue.count) }
    private func insert(_ song: Item, at place: Int) {
        guard !Jellyfin.shared.allowed([song]).isEmpty else { return }
        guard self.song != nil else { play([song]); return }
        queue.insert(song, at: place)
        original.append(song)
        queueChanged()
    }
    private func queueChanged() {
        disarm()
        // The next song is already on its way in, and it's no longer the next song.
        if let blend, !blend.entered, following(automatic: true).map({ queue[$0] }) != blend.mix.to { return begin(at: time) }
        loadUpcoming()
    }

    func stop() {
        report("/Stopped")
        giveUp()
        disarm()
        AutoMix.shared.clear()
        player.pause()
        current = nil
        upcoming = nil
        blend = nil
        player.removeAllItems()
        queue = []
        original = []
        index = 0
        time = 0
        remote(on: false)
    }

    // MARK: Playing

    private func following(automatic: Bool) -> Int? {
        if automatic && repeats == .one { return index }
        if index + 1 < queue.count { return index + 1 }
        return repeats == .all && !queue.isEmpty ? 0 : nil
    }

    private func load(_ song: Item, original: Bool = false, again: Bool = false) -> AVPlayerItem? {
        if !original, let file = SongCache.shared.ready(song) { return tapped(AVPlayerItem(asset: SongFile.asset(file))) }
        return Jellyfin.shared.songURL(song, original: original, again: again).map { tapped(AVPlayerItem(url: $0)) }
    }

    private func begin(original: Bool = false, at start: Double = 0, fails: Int = 0) {
        giveUp()
        // The first new try is for a service that was only restarting. After that it should look for the song afresh.
        guard let song, let item = load(song, original: original, again: fails > 1) else { return }
        retried = original
        self.fails = fails
        disarm()
        upcoming = nil
        blend = nil
        if start > 0 { item.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil) }
        player.removeAllItems()
        player.insert(item, after: nil)
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        remote(on: true)
        player.play()
        started(song, item)
        time = start
    }

    /// Waits a little longer each time, about 15 seconds in all, and then plays on from the same spot.
    private func tryAgain() {
        let wait = [3, 5, 7][fails], count = fails + 1, id = song?.online?.videoId ?? ""
        NSLog("Marquee: trying %@ again in %d s", id, wait)
        // iOS puts an app that isn't making sound to sleep, unless it asks for a moment.
        let awake = UIApplication.shared.beginBackgroundTask(withName: "song")
        again = Task {
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { again = nil; begin(at: time, fails: count) }
            UIApplication.shared.endBackgroundTask(awake)
        }
        // Otherwise the queue would move on to the next song by itself.
        upcoming = nil
        player.removeAllItems()
    }
    private func giveUp() {
        again?.cancel()
        again = nil
    }

    private func started(_ song: Item, _ item: AVPlayerItem) {
        time = 0
        reported = 0
        current = item
        failure = item.observe(\.status, options: [.initial, .new]) { item, _ in
            guard item.status == .failed else { return }
            NSLog("Marquee: song failed: %@", String(describing: item.error))
            Task { @MainActor in
                let me = MusicPlayer.shared
                guard me.current === item else { return }
                if !me.retried, me.song?.online == nil { me.begin(original: true); return }
                if me.song?.online != nil, me.fails < 3 { return me.tryAgain() }
                me.problem = "Couldn't play \(me.song?.title ?? "this song")."
                me.player.pause()
            }
        }
        if song.online == nil {
            Task { await Jellyfin.shared.post("/Sessions/Playing", ["ItemId": song.id, "CanSeek": true, "PlayMethod": "DirectStream", "PositionTicks": 0, "IsPaused": false]) }
        }
        showOnLockScreen()
        loadUpcoming()
        loadArt(song)
    }

    private func loadUpcoming() {
        if let old = upcoming?.item, old !== player.currentItem { player.remove(old) }
        upcoming = nil
        guard player.currentItem != nil, let n = following(automatic: true) else { return AutoMix.shared.clear() }
        // While a transition plays, the song after it is already in the same item.
        if let blend, !blend.entered { return }
        guard let item = load(queue[n]) else { return }
        player.insert(item, after: player.currentItem)
        upcoming = (item, n)
        planMix()
    }

    // MARK: Mixing into the next song

    func mixChanged() {
        disarm()
        AutoMix.shared.clear()
        planMix()
    }

    private func planMix() {
        guard rate == 1, let song, let item = player.currentItem, let n = following(automatic: true), blend?.entered != false else { return AutoMix.shared.clear() }
        let next = queue[n]
        // In a blend the song's sound comes from the copy that was fetched for it.
        let file = blend != nil ? SongCache.shared.ready(song) : (item.asset as? AVURLAsset).flatMap { $0.url.isFileURL ? $0.url : nil }
        Task {
            // Songs that arrive in pieces have no tracks to look at.
            var streamed = false
            if file == nil { streamed = (try? await item.asset.loadTracks(withMediaType: .audio))?.isEmpty ?? true }
            guard player.currentItem === item, self.song == song, following(automatic: true).map({ queue[$0] }) == next else { return }
            AutoMix.shared.prepare(song, next, file: file, streamed: streamed)
        }
    }

    /// Gets the second player ready a few seconds early, and tells it the exact moment to start.
    private func arm() {
        guard armed == nil, playing, rate == 1, let mix = AutoMix.shared.mix, mix.from == song, let item = player.currentItem,
              player.timeControlStatus == .playing, blend?.entered != false, following(automatic: true).map({ queue[$0] }) == mix.to else { return }
        let left = mix.leave - time
        guard left < 10, left > 1.5 else { return }
        let next = AVQueuePlayer(), media = AVPlayerItem(asset: mix.asset)
        media.audioMix = sound(Joiner.curves(mix))
        next.automaticallyWaitsToMinimizeStalling = false
        next.insert(media, after: nil)
        armed = (mix, next, media, false)
        Task {
            for _ in 0..<40 where media.status == .unknown { try? await Task.sleep(for: .milliseconds(50)) }
            guard armed?.item === media else { return }
            guard media.status == .readyToPlay, await next.preroll(atRate: 1) else { return drop(media, "it didn't load") }
            let leave = mix.leave - (blend?.mix.offset ?? 0)
            guard armed?.item === media, playing, let ticking = item.timebase, leave - item.currentTime().seconds > 0.3 else { return drop(media, "too late") }
            fade(item, at: leave)
            next.setRate(1, time: .zero, atHostTime: CMSyncConvertTime(Joiner.time(leave), from: ticking, to: CMClockGetHostTimeClock()))
            armed?.ready = true
            bell = player.addBoundaryTimeObserver(forTimes: [NSValue(time: Joiner.time(leave + AutoMix.join))], queue: .main) {
                MainActor.assumeIsolated { MusicPlayer.shared.takeOver() }
            }
        }
    }

    private func drop(_ media: AVPlayerItem, _ why: String) {
        guard armed?.item === media else { return }
        NSLog("Marquee: mix dropped, %@", why)
        disarm()
        AutoMix.shared.clear()
    }

    /// Calls off a mix that hasn't started. The song just plays on.
    private func disarm() {
        guard let was = armed else { return }
        armed = nil
        was.player.cancelPendingPrerolls()
        was.player.pause()
        was.player.removeAllItems()
        if let bell { player.removeTimeObserver(bell) }
        bell = nil
        guard let item = player.currentItem else { return }
        if let blend { item.audioMix = sound(Joiner.curves(blend.mix)) } else { item.audioMix = nil; _ = tapped(item) }
    }

    /// Turns the playing song down over the same moment the transition comes up.
    private func fade(_ item: AVPlayerItem, at leave: Double) {
        let range = CMTimeRange(start: Joiner.time(leave), duration: Joiner.time(AutoMix.join))
        if let blend {
            let curves = Joiner.curves(blend.mix)
            curves[1].setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: range)
            item.audioMix = sound(curves)
        } else if let track = item.asset.tracks(withMediaType: .audio).first {
            let curve = AVMutableAudioMixInputParameters(track: track)
            curve.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: range)
            item.audioMix = sound([curve])
        }
    }

    private func tapped(_ item: AVPlayerItem) -> AVPlayerItem {
        item.audioTimePitchAlgorithm = .varispeed // slowed songs sound deeper, like a record
        // Only files on the phone know their tracks straight away.
        if soundTap != nil, (item.asset as? AVURLAsset)?.url.isFileURL == true, let track = item.asset.tracks(withMediaType: .audio).first {
            item.audioMix = sound([AVMutableAudioMixInputParameters(track: track)])
        }
        return item
    }

    // MARK: Playground's side of the sound

    /// Whether the song that is playing passes through `soundTap`.
    var tapOn: Bool { player.currentItem?.audioMix?.inputParameters.contains { $0.audioTapProcessor != nil } == true }
    var upNext: Item? { following(automatic: true).map { queue[$0] } }

    /// `soundTap` was set or cleared: use it for what is already loaded too.
    func soundChanged() {
        disarm()
        if let item = player.currentItem { if let blend { item.audioMix = sound(Joiner.curves(blend.mix)) } else { item.audioMix = nil; _ = tapped(item) } }
        if let item = upcoming?.item { item.audioMix = nil; _ = tapped(item) }
        player.currentItem?.audioTimePitchAlgorithm = .varispeed
    }

    /// Swaps songs that are streaming for their copies on the phone, once those have arrived, at the same spot.
    func useFiles() {
        func streams(_ item: AVPlayerItem?) -> Bool { (item?.asset as? AVURLAsset).map { !$0.url.isFileURL } ?? false }
        guard soundTap != nil, let song else { return }
        if streams(player.currentItem), SongCache.shared.ready(song) != nil {
            let going = playing
            begin(at: time)
            if !going { pause() }
        } else if streams(upcoming?.item), let next = upNext, SongCache.shared.ready(next) != nil { loadUpcoming() }
    }

    private func sound(_ curves: [AVMutableAudioMixInputParameters]) -> AVAudioMix {
        for c in curves { c.audioTapProcessor = soundTap?() }
        let mix = AVMutableAudioMix()
        mix.inputParameters = curves
        return mix
    }

    /// The transition is playing: from here on the second player is the player.
    private func takeOver(late: Bool = false) {
        guard let ready = armed, ready.ready else { return }
        guard ready.player.rate > 0, ready.item.currentTime().seconds > 0 else {
            if late { drop(ready.item, "it didn't start") }
            return
        }
        armed = nil
        let old = player
        old.volume = 0
        for observer in [clock, bell].compactMap({ $0 }) { old.removeTimeObserver(observer) }
        bell = nil
        watchers = []
        upcoming = nil
        failure = nil
        blend = (ready.mix, false)
        player = ready.player
        player.automaticallyWaitsToMinimizeStalling = true
        watch()
        old.pause()
        old.removeAllItems()
        tick(player.currentTime().seconds)
    }

    /// The next song has come in, so the screen changes to it.
    private func enter(_ mix: AutoMix.Mix) {
        guard let item = player.currentItem, let n = following(automatic: true) else { return }
        if let song, song.online == nil {
            let id = song.id, ticks = song.runTimeTicks ?? 0
            Task { await Jellyfin.shared.post("/Sessions/Playing/Stopped", ["ItemId": id, "PositionTicks": ticks]) }
        }
        blend = (mix, true)
        index = n
        retried = false
        fails = 0
        started(mix.to, item)
    }

    /// The player has moved on to the song that was waiting, or run out.
    private func itemChanged() {
        if let next = upcoming, player.currentItem === next.item {
            if let song, song.online == nil {
                let id = song.id, ticks = song.runTimeTicks ?? 0
                Task { await Jellyfin.shared.post("/Sessions/Playing/Stopped", ["ItemId": id, "PositionTicks": ticks]) }
            }
            index = next.index
            upcoming = nil
            blend = nil
            disarm()
            retried = false
            fails = 0
            if let song { started(song, next.item) }
        } else if player.currentItem == nil, let next = upcoming, next.item.status == .failed {
            index = next.index // the queue drops a song that failed while waiting, so give it its second try
            begin(original: song?.online == nil)
        } else if player.currentItem == nil, song != nil, again == nil {
            time = 0
            showOnLockScreen()
        }
    }

    private func statusChanged() {
        // Paused by a phone call, or waiting for the network: the moment that was planned is no longer right.
        if player.timeControlStatus != .playing { disarm() }
        let now = again != nil || player.timeControlStatus != .paused && player.currentItem != nil
        guard now != playing else { return }
        playing = now
        showOnLockScreen()
        report("/Progress")
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, player.currentItem != nil else { return }
        var seconds = seconds
        if let now = blend {
            if !now.entered, seconds >= now.mix.enter { enter(now.mix) }
            seconds = blend?.entered == true ? max(0, seconds + now.mix.offset) : min(now.mix.leave + seconds, length)
        }
        time = seconds
        if let armed {
            if armed.ready, seconds >= armed.mix.leave + 0.1 { return takeOver(late: true) }
        } else { arm() }
        if abs(seconds - reported) > 10 { reported = seconds; report("/Progress") }
    }

    private func report(_ what: String) {
        guard let song, song.online == nil, player.currentItem != nil else { return }
        let body: [String: Any] = ["ItemId": song.id, "PositionTicks": Int64(time * 1e7), "IsPaused": !playing, "PlayMethod": "DirectStream"]
        Task { await Jellyfin.shared.post("/Sessions/Playing" + what, body) }
    }

    // MARK: Lock screen, Control Centre and headphones

    /// Off while a film is open, so its own controls get the buttons.
    func remote(on: Bool) {
        if !on { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        guard on != remoteOn else { return }
        remoteOn = on
        let c = MPRemoteCommandCenter.shared()
        let actions: [(MPRemoteCommand, @MainActor (MusicPlayer, MPRemoteCommandEvent) -> Void)] = [
            (c.playCommand, { p, _ in p.resume() }), (c.pauseCommand, { p, _ in p.pause() }),
            (c.togglePlayPauseCommand, { p, _ in p.toggle() }),
            (c.nextTrackCommand, { p, _ in p.next() }), (c.previousTrackCommand, { p, _ in p.previous() }),
            (c.changePlaybackPositionCommand, { p, e in if let e = e as? MPChangePlaybackPositionCommandEvent { p.seek(to: e.positionTime) } }),
        ]
        for (command, action) in actions {
            command.removeTarget(nil)
            guard on else { continue }
            command.addTarget { event in
                MainActor.assumeIsolated { action(MusicPlayer.shared, event) }
                return .success
            }
        }
    }

    private func showOnLockScreen() {
        guard remoteOn, let song else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artistLine, MPMediaItemPropertyAlbumTitle: song.album ?? "",
            MPMediaItemPropertyPlaybackDuration: length, MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let art, art.id == song.id {
            let image = art.image
            // iOS asks for the picture on its own queue, so this must not be tied to the main one.
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArt(_ song: Item) {
        guard let url = Jellyfin.shared.picture(song, .poster, width: 800) else { return }
        Task {
            guard let image = await Pictures.load(url), self.song == song else { return }
            art = (song.id, image)
            showOnLockScreen()
        }
    }
}
