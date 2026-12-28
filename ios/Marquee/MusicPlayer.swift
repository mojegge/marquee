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

    @ObservationIgnored private let player = AVQueuePlayer()
    /// The order before shuffling.
    @ObservationIgnored private var original: [Item] = []
    /// The next song, already loading so there is no gap.
    @ObservationIgnored private var upcoming: (item: AVPlayerItem, index: Int)?
    @ObservationIgnored private var current: AVPlayerItem?
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []
    @ObservationIgnored private var failure: NSKeyValueObservation?
    @ObservationIgnored private var art: (id: String, image: UIImage)?
    /// This song is already on its second way of loading.
    @ObservationIgnored private var retried = false
    @ObservationIgnored private var reported = 0.0
    @ObservationIgnored private var remoteOn = false

    private init() {
        watchers = [
            player.observe(\.timeControlStatus) { _, _ in Task { @MainActor in MusicPlayer.shared.statusChanged() } },
            player.observe(\.currentItem) { _, _ in Task { @MainActor in MusicPlayer.shared.itemChanged() } },
        ]
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { t in
            MainActor.assumeIsolated { MusicPlayer.shared.tick(t.seconds) }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            // Carry on after a phone call.
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue,
                  let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume) else { return }
            MainActor.assumeIsolated { if MusicPlayer.shared.remoteOn { MusicPlayer.shared.resume() } }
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
    func pause() { player.pause() }
    func resume() {
        guard song != nil else { return }
        if player.currentItem == nil { begin(); return }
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
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in MusicPlayer.shared.showOnLockScreen(); MusicPlayer.shared.report("/Progress") }
        }
    }

    func toggleShuffle() {
        guard let song else { return }
        shuffled.toggle()
        queue = shuffled ? [song] + original.filter { $0 != song }.shuffled() : original
        index = queue.firstIndex(of: song) ?? 0
        loadUpcoming()
    }
    func cycleRepeat() {
        repeats = repeats == .off ? .all : repeats == .all ? .one : .off
        loadUpcoming()
    }

    func playNext(_ song: Item) { insert(song, at: index + 1) }
    func addToQueue(_ song: Item) { insert(song, at: queue.count) }
    private func insert(_ song: Item, at place: Int) {
        guard !Jellyfin.shared.allowed([song]).isEmpty else { return }
        guard self.song != nil else { play([song]); return }
        queue.insert(song, at: place)
        original.append(song)
        loadUpcoming()
    }

    func stop() {
        report("/Stopped")
        player.pause()
        current = nil
        upcoming = nil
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

    private func load(_ song: Item, original: Bool = false) -> AVPlayerItem? { Jellyfin.shared.songURL(song, original: original).map { AVPlayerItem(url: $0) } }

    private func begin(original: Bool = false) {
        guard let song, let item = load(song, original: original) else { return }
        retried = original
        upcoming = nil
        player.removeAllItems()
        player.insert(item, after: nil)
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        remote(on: true)
        player.play()
        started(song, item)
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
        guard player.currentItem != nil, let n = following(automatic: true), let item = load(queue[n]) else { return }
        player.insert(item, after: player.currentItem)
        upcoming = (item, n)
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
            retried = false
            if let song { started(song, next.item) }
        } else if player.currentItem == nil, let next = upcoming, next.item.status == .failed {
            index = next.index // the queue drops a song that failed while waiting, so give it its second try
            begin(original: song?.online == nil)
        } else if player.currentItem == nil, song != nil {
            time = 0
            showOnLockScreen()
        }
    }

    private func statusChanged() {
        let now = player.timeControlStatus != .paused && player.currentItem != nil
        guard now != playing else { return }
        playing = now
        showOnLockScreen()
        report("/Progress")
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, player.currentItem != nil else { return }
        time = seconds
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
