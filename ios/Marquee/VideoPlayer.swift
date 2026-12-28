import AVKit
import Observation
import UIKit
import VideoToolbox

/// Opens films and episodes in Apple's own player, which brings its glass controls, AirPlay and picture in picture.
@MainActor @Observable
final class VideoPlayer: NSObject {
    static let shared = VideoPlayer()

    /// Sound and subtitles picked by hand. Nil leaves it to the usual rules; -1 is no subtitles.
    struct Choice: Equatable { var audio: Int?; var subtitle: Int? }

    private(set) var opening = false
    var problem: String?
    /// Goes up each time a film closes, so pages can refresh how far you got.
    private(set) var closed = 0

    private struct Playing {
        var item: Item
        var source: MediaSource
        var session: String
        var method: String
        var audio: Int?
        var subtitle: Int
        var choice: Choice
        var next: Item?
        var start: Double
    }

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var now: Playing?
    @ObservationIgnored private var controller: AVPlayerViewController?
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var subtitles: SubtitleReader?
    @ObservationIgnored private let caption = CaptionLabel()
    @ObservationIgnored private(set) var inPicture = false
    /// What is in the player now.
    var film: Item? { now?.item }
    @ObservationIgnored private var reported = 0.0
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []

    private override init() {
        super.init()
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { t in
            MainActor.assumeIsolated { VideoPlayer.shared.tick(t.seconds) }
        }
        watchers = [player.observe(\.timeControlStatus) { _, _ in
            Task { @MainActor in VideoPlayer.shared.report("/Progress") }
        }]
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { note in
            let ended = note.object as? AVPlayerItem
            MainActor.assumeIsolated { if ended != nil, ended === VideoPlayer.shared.player.currentItem { VideoPlayer.shared.ended() } }
        }
    }

    /// Plays a film or episode. A show plays its next episode.
    /// `converted` asks the server to repackage the file, for when the untouched one won't play.
    /// `together` is set when a room asks. Anything else played while in a room takes the room along.
    func play(_ item: Item, from start: Double? = nil, choice: Choice = Choice(), converted: Bool = false, together: Bool = false) {
        guard !opening else { return }
        opening = true
        job = Task {
            defer { opening = false }
            do {
                var item = item
                if item.type == "Series" || item.type == "Season" { item = try await nextEpisode(of: item.type == "Season" ? item.seriesId ?? item.id : item.id) }
                item = try await Jellyfin.shared.item(item.id)
                if !together, await Together.shared.take(item, from: start ?? item.resumeSeconds) { return }
                try await open(item, from: start, choice: choice, converted: converted)
            } catch {
                guard !Task.isCancelled else { return }
                if converted { controller?.dismiss(animated: true); finish(leaving: true) }
                problem = (error as? URLError)?.code == .timedOut ? "This title is taking too long to answer. Try again, or pick another." : error.localizedDescription
            }
        }
    }

    func cancelOpening() { job?.cancel() }
    /// Returns once nothing is opening any more.
    func settled() async { await job?.value }
    func close() { controller?.dismiss(animated: true); finish(leaving: true) }
    /// In a room everyone goes at the same speed, so Apple's speed menu is put away.
    func showSpeeds() { controller?.speeds = Together.shared.room == nil ? AVPlaybackSpeed.systemDefaultSpeeds : [] }

    func nextEpisode(of series: String) async throws -> Item {
        let jf = Jellyfin.shared
        if let up = try await jf.list("/Shows/NextUp", ["SeriesId": series, "Limit": 1, "EnableResumable": true]).first { return up }
        if let first = try await jf.list("/Shows/\(series)/Episodes", ["Limit": 1]).first { return first }
        throw Problem("There is no episode to play.")
    }

    /// How a title will reach the phone.
    struct Stream {
        var url: URL
        var source: MediaSource
        var session: String
        var method: String
        var audio: Int?
        var subtitle: Int
        /// Subtitles for the app to draw. Nil when there are none, or when the server draws them into the picture.
        var track: MediaStream?

        @MainActor func playerItem(_ item: Item) -> AVPlayerItem {
            // Jellyfin sends on-demand titles as "application/force-download", which iOS refuses to play, so say what they are.
            let media = AVPlayerItem(asset: AVURLAsset(url: url, options: method == "DirectPlay" ? [AVURLAssetOverrideMIMETypeKey: "video/mp4"] : nil))
            media.externalMetadata = VideoPlayer.metadata(item)
            return media
        }
    }

    /// Works out the best way to play a title. Marquee TV uses it too.
    static func stream(_ item: Item, from start: Double, choice: Choice = Choice(), converted: Bool = false) async throws -> Stream {
        let jf = Jellyfin.shared
        let bitrate = 140_000_000
        func ask(audio: Int?, subtitle: Int?, direct: Bool, source: String?) async throws -> PlaybackInfo {
            var body: [String: Any] = [
                "UserId": jf.me?.userId ?? "", "DeviceProfile": Self.profile(direct: direct, bitrate: bitrate), "StartTimeTicks": Int64(start * 1e7),
                "AutoOpenLiveStream": true, "MaxStreamingBitrate": bitrate, "EnableDirectPlay": direct, "EnableDirectStream": true,
                "EnableTranscoding": true, "SubtitleStreamIndex": subtitle ?? -1]
            body["AudioStreamIndex"] = audio
            body["MediaSourceId"] = source
            return try await jf.playbackInfo(item.id, body)
        }

        var info = try await ask(audio: choice.audio, subtitle: nil, direct: !converted, source: nil)
        guard let first = info.mediaSources?.first else { throw Problem("The server can't play this one.") }
        let audio = choice.audio ?? Self.pickAudio(first, original: item.originalLanguage)
        let subtitle = choice.subtitle ?? Self.pickSubtitle(first, audio: audio)
        let track = first.subtitles.first { $0.index == subtitle }
        // Picture subtitles (from Blu-rays) can only be drawn into the film by the server.
        let burned = track != nil && track?.isTextSubtitleStream != true
        let direct = !converted && !burned && Self.canPlayFile(first, audio: audio)
        if !direct || audio != first.defaultAudioStreamIndex {
            info = try await ask(audio: audio, subtitle: burned ? subtitle : nil, direct: direct, source: first.id)
        }
        guard let source = info.mediaSources?.first else { throw Problem("The server can't play this one.") }

        let url: URL?, method: String
        if direct, source.supportsDirectPlay == true {
            url = jf.fileURL(item.id, source, info.playSessionId)
            method = "DirectPlay"
        } else {
            url = source.transcodingUrl.flatMap { URL(string: jf.base + $0) }
            method = "Transcode"
        }
        guard let url else { throw Problem("The server can't play this one.") }
        return Stream(url: url, source: source, session: info.playSessionId ?? "", method: method, audio: audio, subtitle: subtitle, track: burned ? nil : track)
    }

    private func open(_ item: Item, from start: Double?, choice: Choice, converted: Bool) async throws {
        let jf = Jellyfin.shared
        let start = start ?? item.resumeSeconds
        let stream = try await Self.stream(item, from: start, choice: choice, converted: converted)
        try Task.checkCancellation()

        finish(leaving: false)
        MusicPlayer.shared.pause()
        MusicPlayer.shared.remote(on: false)
        now = Playing(item: item, source: stream.source, session: stream.session, method: stream.method, audio: stream.audio, subtitle: stream.subtitle, choice: choice, start: start)
        reported = start

        let media = stream.playerItem(item)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.replaceCurrentItem(with: media)
        watchers.removeLast(max(0, watchers.count - 1))
        watchers.append(media.observe(\.status) { media, _ in
            guard media.status == .failed else { return }
            let why = media.error?.localizedDescription ?? "Try again in a moment."
            NSLog("Marquee: film failed: %@", String(describing: media.error))
            Task { @MainActor in VideoPlayer.shared.failed(media, why) }
        })
        if start > 1 { await player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }

        caption.text = nil
        subtitles = nil
        if let track = stream.track { subtitles = SubtitleReader(item: item.id, source: stream.source, track: track, from: start) }
        present()
        if Together.shared.room?.item.id == item.id { player.pause(); Together.shared.placed() } else { player.play() }
        report("", extra: ["CanSeek": true])
        if item.type == "Episode", let series = item.seriesId {
            let after = try? await jf.list("/Shows/\(series)/Episodes", ["StartItemId": item.id, "Limit": 2])
            if now?.item == item { now?.next = after?.first { $0 != item } }
        }
    }

    private func present() {
        guard controller == nil else { return }
        let c = AVPlayerViewController()
        c.player = player
        c.delegate = self
        c.allowsPictureInPicturePlayback = true
        c.canStartPictureInPictureAutomaticallyFromInline = true
        controller = c
        show(c)
        // Subtitles sit over the picture and under the controls.
        guard let overlay = c.contentOverlayView else { return }
        overlay.addSubview(caption)
        caption.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            caption.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            caption.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor, multiplier: 0.86),
            caption.bottomAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.bottomAnchor, constant: -28),
        ])
        PartyBar.dress(c)
        showSpeeds()
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        c.view.addGestureRecognizer(tap)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let party = Together.shared
        if let bar = party.bar, party.panel, !bar.bounds.contains(tap.location(in: bar)) { party.panel = false } else { party.poke() }
    }

    private func show(_ c: UIViewController) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState != .background }
        var top = (scene?.keyWindow ?? scene?.windows.first)?.rootViewController
        while let above = top?.presentedViewController, !above.isBeingDismissed { top = above }
        top?.present(c, animated: true)
    }

    private func tick(_ seconds: Double) {
        guard now != nil, seconds.isFinite else { return }
        let line = subtitles?.line(at: seconds)
        if caption.text != line { caption.text = line }
        if abs(seconds - reported) > 10 { reported = seconds; report("/Progress") }
    }

    private func ended() {
        guard let was = now else { return }
        guard let next = was.next else { controller?.dismiss(animated: true); finish(leaving: true); return }
        // Keep "no subtitles" for the next episode; track numbers can differ from file to file.
        play(next, from: 0, choice: Choice(audio: nil, subtitle: was.choice.subtitle == -1 ? -1 : nil))
    }

    private func failed(_ media: AVPlayerItem, _ why: String) {
        guard media === player.currentItem else { return }
        if let was = now, was.method == "DirectPlay", !opening {
            let t = player.currentTime().seconds
            play(was.item, from: t.isFinite && t > 1 ? t : was.start, choice: was.choice, converted: true)
            return
        }
        controller?.dismiss(animated: true)
        finish(leaving: true)
        problem = "This couldn't be played. " + why
    }

    private func report(_ what: String, extra: [String: Any] = [:]) {
        guard let now else { return }
        let t = player.currentTime().seconds
        var body: [String: Any] = ["ItemId": now.item.id, "MediaSourceId": now.source.id ?? "", "PlaySessionId": now.session,
                                   "PositionTicks": Int64((t.isFinite ? max(0, t) : 0) * 1e7), "IsPaused": player.timeControlStatus == .paused,
                                   "PlayMethod": now.method, "SubtitleStreamIndex": now.subtitle]
        body["AudioStreamIndex"] = now.audio
        body.merge(extra) { $1 }
        Task { await Jellyfin.shared.post("/Sessions/Playing" + what, body) }
    }

    #if DEBUG
    var summary: String { "\(player.currentTime().seconds) status \(player.currentItem?.status.rawValue ?? -1) \(player.timeControlStatus.rawValue) caption \(caption.text ?? "none") error \(String(describing: player.currentItem?.error))" }
    #endif

    /// Saves where you got to and lets the server stop converting.
    private func finish(leaving: Bool) {
        if let was = now {
            report("/Stopped")
            now = nil
            if was.method == "Transcode" { Task { await Jellyfin.shared.stopConverting(was.session) } }
        }
        guard leaving else { return }
        Together.shared.leave()
        job?.cancel() // closing the player also stops a second try that is still loading
        player.pause()
        player.replaceCurrentItem(with: nil)
        subtitles = nil
        controller = nil
        inPicture = false
        // Give the server a moment to save it before pages ask again.
        Task { try? await Task.sleep(for: .milliseconds(600)); closed += 1 }
    }

    // MARK: What this phone can play

    private static func profile(direct: Bool, bitrate: Int) -> [String: Any] {
        let av1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) ? ",av1" : ""
        return [
            "MaxStreamingBitrate": bitrate, "MaxStaticBitrate": bitrate, "MusicStreamingTranscodingBitrate": 320_000,
            "DirectPlayProfiles": direct ? [["Container": "mp4,m4v,mov", "Type": "Video", "VideoCodec": "h264,hevc" + av1, "AudioCodec": "aac,mp3,ac3,eac3,flac,alac"]] : [],
            "TranscodingProfiles": [["Container": "mp4", "Type": "Video", "AudioCodec": "aac,ac3,eac3", "VideoCodec": "hevc,h264", "Context": "Streaming",
                                     "Protocol": "hls", "MaxAudioChannels": "6", "MinSegments": "1", "BreakOnNonKeyFrames": true] as [String: Any]],
            "ContainerProfiles": [Any](),
            "CodecProfiles": [["Type": "Video", "Codec": "h264", "Conditions": [["Condition": "LessThanEqual", "Property": "VideoLevel", "Value": "52"]]] as [String: Any]],
            "SubtitleProfiles": ["vtt", "srt", "ass", "ssa", "subrip"].map { ["Format": $0, "Method": "External"] }
                + ["pgssub", "dvdsub", "dvbsub"].map { ["Format": $0, "Method": "Encode"] },
        ]
    }

    /// A file played untouched always uses its first soundtrack, and iOS shows no picture for some HEVC files.
    private static func canPlayFile(_ s: MediaSource, audio: Int?) -> Bool {
        if s.audio.count > 1, s.audio.first?.index != audio { return false }
        let video = s.mediaStreams?.first { $0.type == "Video" }
        return !["hev1", "dvhe"].contains((video?.codecTag ?? "").lowercased())
    }

    static func pickAudio(_ s: MediaSource, original: String?) -> Int? {
        guard let usual = s.audio.first(where: { $0.index == s.defaultAudioStreamIndex }) ?? s.audio.first else { return s.defaultAudioStreamIndex }
        let normal = s.audio.filter { !$0.isExtra }
        let code: (String?) -> String = { String(($0 ?? "").lowercased().prefix(2)) }
        if !usual.isEnglish, let english = normal.first(where: \.isEnglish), original == nil || code(original) != code(usual.language) { return english.index }
        return (normal.contains(usual) ? usual : normal.first { $0.language == usual.language } ?? normal.first ?? usual).index
    }

    /// Forced subtitles always; English ones when the sound isn't English.
    static func pickSubtitle(_ s: MediaSource, audio: Int?) -> Int {
        let sound = s.audio.first { $0.index == audio }
        let tracks = s.subtitles.filter { $0.isTextSubtitleStream == true } + s.subtitles.filter { $0.isTextSubtitleStream != true }
        if let forced = tracks.first(where: { $0.isForced == true && (sound?.language == nil || $0.language == nil || $0.language == sound?.language) }) { return forced.index }
        if let language = sound?.language, language != "und", !language.lowercased().hasPrefix("en"), let english = tracks.first(where: \.isEnglish) { return english.index }
        return -1
    }

    private static func metadata(_ item: Item) -> [AVMetadataItem] {
        func make(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m
        }
        let episode = item.type == "Episode"
        return [make(.commonIdentifierTitle, episode ? item.seriesName ?? item.title : item.title),
                make(.iTunesMetadataTrackSubTitle, episode ? "\(item.episodeCode) · \(item.title)" : item.productionYear.map(String.init) ?? "")]
    }
}

extension VideoPlayer: AVPlayerViewControllerDelegate {
    func playerViewController(_ c: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator) {
        coordinator.animate(alongsideTransition: nil) { context in
            let cancelled = context.isCancelled
            MainActor.assumeIsolated { if !cancelled, !self.inPicture, self.controller === c { self.finish(leaving: true) } }
        }
    }
    func playerViewControllerWillStartPictureInPicture(_ c: AVPlayerViewController) { inPicture = true }
    func playerViewController(_ c: AVPlayerViewController, failedToStartPictureInPictureWithError error: any Error) { inPicture = false }
    func playerViewControllerDidStopPictureInPicture(_ c: AVPlayerViewController) {
        // Closed from the small window rather than brought back.
        if inPicture, controller === c { finish(leaving: true) }
    }
    func playerViewController(_ c: AVPlayerViewController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        inPicture = false
        if c.presentingViewController == nil { show(c) }
        done(true)
    }
}

extension VideoPlayer: UIGestureRecognizerDelegate {
    /// Apple's own taps carry on as usual.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// White text on a soft dark box, sized for the screen.
final class CaptionLabel: UILabel {
    init() {
        super.init(frame: .zero)
        numberOfLines = 0
        textAlignment = .center
        textColor = .white
        font = .systemFont(ofSize: UIDevice.current.userInterfaceIdiom == .pad ? 26 : 19, weight: .semibold)
        backgroundColor = .black.withAlphaComponent(0.55)
        layer.cornerRadius = 6
        clipsToBounds = true
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var text: String? { didSet { isHidden = (text ?? "").isEmpty } }
    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: 8, dy: 3)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + 16, height: s.height + 6)
    }
    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines n: Int) -> CGRect {
        super.textRect(forBounds: bounds.insetBy(dx: 8, dy: 3), limitedToNumberOfLines: n).insetBy(dx: -8, dy: -3)
    }
}

/// Subtitles for one film. Tracks inside the file are read five minutes at a time through Marquee's own service, because
/// Jellyfin reads the whole film before it hands over the first line. Separate files come from Jellyfin in one go.
@MainActor
final class SubtitleReader {
    struct Cue { var start: Double, end: Double, text: String }
    private var cues: [Cue] = []
    private var job: Task<Void, Never>?
    /// The stretch that has been read, or is being read.
    private var from = 0.0, to = 0.0
    private var whole = false, tries = 0
    private let item: String, source: MediaSource, track: MediaStream, place: Int?

    init(item: String, source: MediaSource, track: MediaStream, from start: Double) {
        self.item = item
        self.source = source
        self.track = track
        place = track.isExternal == true ? nil : source.subtitles.filter { $0.isExternal != true }.firstIndex(of: track)
        if place == nil { readWhole() } else { read(from: start) }
    }
    deinit { job?.cancel() }

    func line(at t: Double) -> String? {
        if !whole {
            if t < from - 1 || t > to { read(from: t) } else if t > to - 60, job == nil { read(from: to, more: true) }
        }
        let lines = cues.filter { $0.start <= t && t < $0.end }.map(\.text)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private func read(from start: Double, more: Bool = false) {
        job?.cancel()
        let start = max(0, start)
        if !more { from = start }
        to = start + 300
        guard let request = Jellyfin.shared.serviceRequest("/subtitles", [
            "item": item, "source": source.id, "track": place, "from": start, "big": (source.bitrate ?? 0) > 25_000_000 ? 1 : nil], timeout: 60) else { return }
        job = Task { [weak self] in
            var finished = false
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("no subtitles") }
                struct Line: Decodable { var s: Double?; var e: Double?; var t: String?; var to: Double? }
                for try await line in bytes.lines where line.hasPrefix("data:") {
                    guard let l = try? JSONDecoder().decode(Line.self, from: Data(line.dropFirst(5).utf8)) else { continue }
                    if l.to != nil { finished = true; break }
                    if let s = l.s, let e = l.e, let t = l.t { self?.add(Cue(start: s, end: e, text: Self.clean(t))) }
                }
            } catch {}
            guard !Task.isCancelled, let self else { return }
            self.job = nil
            if finished { self.tries = 0; return }
            self.tries += 1
            if self.tries > 1 { self.readWhole() } else { self.read(from: start, more: more) }
        }
    }

    private func readWhole() {
        whole = true
        job?.cancel()
        let jf = Jellyfin.shared
        guard let url = URL(string: "\(jf.base)/Videos/\(item)/\(source.id ?? item)/Subtitles/\(track.index)/0/Stream.vtt?" + Jellyfin.query(["ApiKey": jf.me?.token])) else { return }
        job = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 1800)),
                  let text = String(data: data, encoding: .utf8) else { return }
            self?.cues = Self.parse(vtt: text)
        }
    }

    private func add(_ cue: Cue) {
        if !cues.contains(where: { abs($0.start - cue.start) < 0.05 && $0.text == cue.text }) { cues.append(cue) }
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: #"<[^>]+>|\{\\[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    static func parse(vtt: String) -> [Cue] {
        func seconds(_ s: Substring) -> Double {
            s.replacingOccurrences(of: ",", with: ".").split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
        }
        return vtt.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = lines[i].split(separator: " ").filter { $0.contains(":") && !$0.contains("-->") }
            let text = clean(lines[(i + 1)...].joined(separator: "\n"))
            guard times.count >= 2, !text.isEmpty else { return nil }
            return Cue(start: seconds(times[0]), end: seconds(times[1]), text: text)
        }
    }
}
