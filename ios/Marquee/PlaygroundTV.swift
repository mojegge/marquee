import AVFoundation
import Observation
import SwiftUI

// MARK: What's on

/// Channels made from the library. What's on is worked out from the clock and the titles' ids with the same sums as the website's
/// fun.js, so every screen agrees and the server does nothing. Change one and the other must change too.
struct TVChannel: Identifiable {
    var number = 0
    let name: String
    let items: [Item]
    /// When each item starts, in milliseconds from the anchor, with the total at the end.
    let starts: [Double]
    var anchor: Double
    var id: Int { number }
    var total: Double { starts.last! }

    struct Slot: Hashable { var item: Item; var start: Double; var end: Double }

    init(_ name: String, _ all: [Item], anchor: Double, ordered: Bool = false) {
        var seen = Set<String>()
        var list = all.filter { (4...300).contains($0.seconds / 60) && seen.insert($0.id).inserted }
        if !ordered {
            let keys = Dictionary(uniqueKeysWithValues: list.map { ($0.id, Self.hash($0.id + name + String(Int(anchor)))) })
            list.sort { (keys[$0.id]!, $0.id) < (keys[$1.id]!, $1.id) }
        }
        self.name = name
        self.anchor = anchor
        items = list
        starts = list.reduce(into: [0]) { $0.append($0.last! + Double($1.runTimeTicks ?? 0) / 1e4) }
    }

    func slot(at t: Double) -> Slot {
        var p = (t - anchor).truncatingRemainder(dividingBy: total)
        if p < 0 { p += total }
        var lo = 0, hi = items.count - 1
        while lo < hi { let m = (lo + hi + 1) / 2; if starts[m] <= p { lo = m } else { hi = m - 1 } }
        return Slot(item: items[lo], start: t - p + starts[lo], end: t - p + starts[lo + 1])
    }

    static func hash(_ s: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for c in s.utf16 { h ^= UInt32(c); h = h &* 16777619 }
        h ^= h >> 13
        h = h &* 1540483477
        return h ^ (h >> 15)
    }
}

@MainActor
enum TVSchedule {
    private static var kept: (key: String, at: Date, channels: [TVChannel])?
    private static let themes: [(String, @Sendable (Item) -> Bool)] = [
        ("Marquee One", { ($0.communityRating ?? 0) >= 7 }), ("Action Max", has("Action")), ("Laugh Track", has("Comedy")), ("Nightmare", has("Horror")),
        ("Orbit", has("Science Fiction", "Sci-Fi")), ("Toon Town", has("Animation")), ("Quest", has("Adventure", "Fantasy")), ("The Edge", has("Thriller", "Mystery")),
        ("Underworld", has("Crime")), ("Date Night", has("Romance")), ("Big Feelings", has("Drama")), ("Rewind", { ($0.productionYear ?? 0) < 2000 }), ("Real Life", has("Documentary"))]
    /// Typical slot lengths in minutes when neither the episode nor series has one.
    private static let regulars: [(name: String, minutes: Double)] = [("Bluey", 7), ("Peppa Pig", 5), ("PAW Patrol", 11), ("Barbie Dreamhouse Adventures", 23), ("Phineas and Ferb", 11), ("Sofia the First", 23)]

    private nonisolated static func has(_ genres: String...) -> @Sendable (Item) -> Bool { { it in !(it.genres ?? []).allSatisfy { !genres.contains($0) } } }

    static func channels() async throws -> [TVChannel] {
        let jf = Jellyfin.shared, kids = jf.look.home == "kids", now = Date.now.timeIntervalSince1970 * 1000
        let first = 1704085200000.0, week = 604800000.0 // Monday 1 January 2024, 5 in the morning
        let thisWeek = first + ((now - first) / week).rounded(.down) * week, day = (now / 86400000).rounded(.down) * 86400000, today = String(Int(day))
        let key = "\(jf.me?.userId ?? "") \(kids) \(today)"
        if let k = kept, k.key == key, k.at.timeIntervalSinceNow > -3600 { return k.channels }

        let common: [String: Any?] = ["EnableImageTypes": "Primary,Backdrop,Thumb", "EnableTotalRecordCount": false]
        var films: [Item], shows: [Item], channels: [TVChannel]
        if kids {
            let all = FilmPool.unique(try await KidsHomeView.all())
            films = all.filter { $0.type == "Movie" }
            shows = all.filter { $0.type == "Series" && KidsHomeView.level($0) == .little }
            let little = films.filter { KidsHomeView.level($0) == .little }, toon = has("Animation")
            channels = [TVChannel("Cartoon Cloud", little.filter(toon), anchor: thisWeek), TVChannel("Story Time", little.filter { !toon($0) }, anchor: thisWeek),
                        TVChannel("Silly Street", films.filter { KidsHomeView.level($0) == .bigger }, anchor: thisWeek)]
            let known = regulars.compactMap { r in shows.first { $0.title == r.name } }
            let others = shows.filter { s in !regulars.contains { $0.name == s.title } && (4...60).contains(s.seconds / 60) }
            shows = Array((known + shuffled(others, today)).prefix(12))
        } else {
            async let f = jf.items(common.merging(["IncludeItemTypes": "Movie", "Fields": "Genres"]) { $1 })
            async let s = jf.items(common.merging(["IncludeItemTypes": "Series"]) { $1 })
            (films, shows) = try await (f, s)
            films = FilmPool.unique(films)
            channels = themes.map { TVChannel($0.0, films.filter($0.1), anchor: thisWeek) }
            shows = Array(shuffled(Array(best(shows).prefix(max(12, shows.count / 2))), today).prefix(6))
        }
        channels = channels.filter { $0.items.count >= 4 }

        // A channel for each of a few shows, starting at a different episode every day.
        var sets: [String: [Item]] = [:]
        await withTaskGroup(of: (String, [Item]).self) { group in
            for show in shows {
                group.addTask {
                    let l = try? await jf.list("/Shows/\(show.id)/Episodes", ["EnableImages": !kids, "Limit": kids ? 100 : 400])
                    return (show.id, (l ?? []).filter { $0.locationType != "Virtual" && ($0.parentIndexNumber ?? 0) != 0 })
                }
            }
            for await (id, l) in group { sets[id] = l }
        }
        var added = 0
        for show in shows where added < (kids ? 10 : 3) {
            var episodes = sets[show.id] ?? []
            if kids {
                let usual = show.runTimeTicks.flatMap { $0 > 0 ? $0 : nil } ?? Int64((regulars.first { $0.name == show.title }?.minutes ?? 0) * 6e8)
                episodes = episodes.filter { ($0.officialRating ?? "").isEmpty || KidsHomeView.little($0.officialRating!) }.map { e in
                    var e = e
                    if (e.runTimeTicks ?? 0) == 0 { e.runTimeTicks = usual }
                    return e
                }
            }
            var c = TVChannel(show.title, episodes, anchor: 0, ordered: true)
            guard c.items.count >= 5 else { continue }
            c.anchor = day - c.starts[Int(TVChannel.hash(show.id + today)) % c.items.count]
            channels.append(c)
            added += 1
        }
        for i in channels.indices { channels[i].number = i + 1 }
        kept = (key, .now, channels)
        return channels
    }

    private static func shuffled(_ l: [Item], _ seed: String) -> [Item] {
        let keys = Dictionary(l.map { ($0.id, TVChannel.hash($0.id + seed)) }) { a, _ in a }
        return l.sorted { keys[$0.id]! < keys[$1.id]! }
    }
    /// Critics blended in, and very new or unreviewed titles marked down.
    private static func best(_ l: [Item]) -> [Item] {
        func score(_ it: Item) -> Double {
            let viewers = (it.communityRating ?? 0) * 10
            guard let critics = it.criticRating, critics > 0 else { return viewers - 12 }
            let out = (it.premiereDate.map { String($0.prefix(19)) + "Z" }).flatMap { try? Date($0, strategy: .iso8601) } ?? Date(timeIntervalSince1970: 0)
            return (viewers + critics) / 2 - (out.timeIntervalSinceNow > -15_800_000 ? 8 : 0)
        }
        return l.map { ($0, score($0)) }.enumerated().sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.map(\.element.0)
    }

    static func name(_ it: Item) -> String { it.type == "Episode" ? "S\(it.parentIndexNumber ?? 0):E\(it.indexNumber.map(String.init) ?? "?") · \(it.title)" : it.title }
    static func clock(_ t: Double) -> String { Date(timeIntervalSince1970: t / 1000).formatted(date: .omitted, time: .shortened) }
}

// MARK: The guide

struct TVGuide: View {
    @State private var channels: [TVChannel]?
    @State private var problem: String?
    @State private var tuned: Int?
    @State private var last = 0
    @State private var now = Date.now.timeIntervalSince1970 * 1000
    @Environment(\.theme) private var theme
    private static let minute = 3.4, hours = 6.0

    var body: some View {
        ScrollView {
            if let channels {
                if channels.isEmpty { ContentUnavailableView("Not enough films or shows yet to run a channel", systemImage: "tv") }
                else {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Always on. Tune in and you land wherever the film or show is right now. Swipe up or down to change channel.").foregroundStyle(.secondary)
                        Button { tuned = min(last, channels.count - 1) } label: { Label("Turn on the TV", systemImage: "play.fill").fontWeight(.semibold).padding(.horizontal, 8).padding(.vertical, 5) }.glassButton(prominent: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.bottom, 14)
                    guide(channels)
                }
            } else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else { Loading().padding(.top, 200) }
        }
        .navigationTitle("Marquee TV").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(30)); now = Date.now.timeIntervalSince1970 * 1000 } }
        .fullScreenCover(isPresented: .init(get: { tuned != nil }, set: { if !$0 { tuned = nil } })) {
            if let channels, let tuned { TVScreen(channels: channels, start: tuned) { last = $0 } }
        }
    }

    private func guide(_ channels: [TVChannel]) -> some View {
        let from = ((now - 600_000) / 1_800_000).rounded(.down) * 1_800_000, until = from + Self.hours * 3_600_000
        func x(_ t: Double) -> Double { (t - from) / 60000 * Self.minute }
        return HStack(alignment: .top, spacing: 6) {
            VStack(spacing: 6) {
                Color.clear.frame(width: 104, height: 22)
                ForEach(channels) { c in
                    Button { tuned = c.number - 1 } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(String(format: "CH %02d", c.number)).font(.caption2.bold()).foregroundStyle(.secondary)
                            Text(c.name).font(.footnote.bold()).lineLimit(2).minimumScaleFactor(0.8)
                        }.padding(8).frame(width: 104, height: 70, alignment: .leading).background(theme.panel, in: .rect(cornerRadius: 12))
                    }.buttonStyle(.plain)
                }
            }.padding(.leading, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    ZStack(alignment: .topLeading) {
                        ForEach(0..<Int(Self.hours * 2), id: \.self) { n in
                            let t = from + Double(n) * 1_800_000
                            Text(TVSchedule.clock(t)).font(.caption.bold()).foregroundStyle(.secondary).offset(x: x(t))
                        }
                    }.frame(height: 22, alignment: .topLeading)
                    ForEach(channels) { c in
                        ZStack(alignment: .topLeading) { ForEach(slots(c, from, until), id: \.start) { s in slot(c, s, x) } }
                            .frame(width: Self.hours * 60 * Self.minute, height: 70, alignment: .topLeading).clipped()
                    }
                }
                .overlay(alignment: .topLeading) { theme.accent.frame(width: 2).offset(x: x(now)).allowsHitTesting(false) }
            }
        }
    }

    private func slots(_ c: TVChannel, _ from: Double, _ until: Double) -> [TVChannel.Slot] {
        var out: [TVChannel.Slot] = [], t = from + 1
        while t < until, out.count < 90 { let s = c.slot(at: t); out.append(s); t = s.end + 1 }
        return out
    }

    @ViewBuilder private func slot(_ c: TVChannel, _ s: TVChannel.Slot, _ x: (Double) -> Double) -> some View {
        let left = max(0, x(s.start)), width = max(4, min(Self.hours * 60 * Self.minute, x(s.end)) - left - 4), on = s.start <= now && s.end > now
        let label = VStack(alignment: .leading, spacing: 3) {
            Text(TVSchedule.name(s.item)).font(.footnote.weight(.semibold))
            Text("\(TVSchedule.clock(s.start)) – \(TVSchedule.clock(s.end))").font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1).padding(.horizontal, width > 40 ? 10 : 2).frame(width: width, height: 70, alignment: .leading)
        .background(theme.panel, in: .rect(cornerRadius: 12))
        .overlay { if on { RoundedRectangle(cornerRadius: 12).fill(theme.accent.opacity(0.24)).allowsHitTesting(false) } }
        .contentShape(.rect)
        Group {
            if on { Button { tuned = c.number - 1 } label: { label } } else { NavigationLink(value: s.item) { label } }
        }.buttonStyle(.plain).offset(x: left)
    }

    private func load() async {
        do {
            channels = try await TVSchedule.channels()
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "tune"), channels?.isEmpty == false { tuned = 0 }
            #endif
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

// MARK: The television

/// Plays whatever a channel is showing. Nothing is reported to Jellyfin: tuning in halfway must not touch Continue watching.
@MainActor @Observable
final class Television {
    private(set) var index = 0
    private(set) var slot: TVChannel.Slot?
    private(set) var noise = true
    private(set) var signal = true
    private(set) var caption: String?
    private(set) var paused = false
    let channels: [TVChannel]
    var channel: TVChannel { channels[index] }

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var subtitles: SubtitleReader?
    @ObservationIgnored private var session: String?
    @ObservationIgnored private var clock: Any?
    @ObservationIgnored private var ended: NSObjectProtocol?

    init(_ channels: [TVChannel]) { self.channels = channels }

    func tune(_ n: Int, now: Bool = false) {
        index = (n + channels.count) % channels.count
        let channel = channel
        noise = true
        signal = true
        paused = false
        caption = nil
        subtitles = nil
        player.pause()
        job?.cancel()
        letGo()
        MusicPlayer.shared.pause()
        MusicPlayer.shared.remote(on: false)
        if clock == nil {
            clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] t in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let line = self.subtitles?.line(at: t.seconds)
                    if line != self.caption { self.caption = line }
                }
            }
        }
        job = Task {
            // Flicking past channels shouldn't start a film on each one.
            if !now { try? await Task.sleep(for: .milliseconds(650)) }
            for converted in [false, true] {
                guard !Task.isCancelled else { return }
                var t = Date.now.timeIntervalSince1970 * 1000, s = channel.slot(at: t)
                if s.end - t < 15000 { t = s.end + 1; s = channel.slot(at: t) }
                slot = s
                do { if try await play(s, converted: converted) { return } } catch { NSLog("Marquee: channel failed: %@", String(describing: error)) }
            }
            if !Task.isCancelled { signal = false }
        }
    }

    private func play(_ s: TVChannel.Slot, converted: Bool) async throws -> Bool {
        let item = try await Jellyfin.shared.item(s.item.id)
        func into() -> Double { max(0, Date.now.timeIntervalSince1970 - s.start / 1000) }
        let stream = try await VideoPlayer.stream(item, from: into(), converted: converted)
        guard !Task.isCancelled else { if stream.method == "Transcode" { await Jellyfin.shared.stopConverting(stream.session) }; return true }
        letGo()
        if stream.method == "Transcode" { session = stream.session }
        let media = stream.playerItem(item)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.replaceCurrentItem(with: media)
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: media, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.tune(self.index, now: true) } }
        }
        let at = into()
        if at > 1 { await player.seek(to: CMTime(seconds: at, preferredTimescale: 600)) }
        if let track = stream.track { subtitles = SubtitleReader(item: item.id, source: stream.source, track: track, from: at) }
        player.play()
        for _ in 0..<600 {
            if Task.isCancelled { return true }
            if media.status == .failed { return false }
            if player.timeControlStatus == .playing { noise = false; return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    func toggle() {
        // Live television: after a pause it carries on from where the channel is by then.
        if paused { tune(index, now: true) } else { player.pause(); paused = true }
    }

    /// Lets the server stop converting the last title.
    private func letGo() {
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        if let session { Task { await Jellyfin.shared.stopConverting(session) } }
        session = nil
    }

    func off() {
        job?.cancel()
        letGo()
        if let clock { player.removeTimeObserver(clock) }
        clock = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        subtitles = nil
    }
}

struct TVScreen: View {
    let left: (Int) -> Void
    @State private var tv: Television
    @State private var first: Int
    @State private var controls = true
    @State private var touched = Date.now
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(channels: [TVChannel], start: Int, left: @escaping (Int) -> Void) {
        self.left = left
        _tv = State(initialValue: Television(channels))
        _first = State(initialValue: start)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PictureView(player: tv.player).ignoresSafeArea()
            if let caption = tv.caption, !tv.noise {
                Text(caption).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: .rect(cornerRadius: 6)).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, controls ? 150 : 28).padding(.horizontal, 24)
            }
            if tv.noise { snow }
            Color.clear.contentShape(.rect).ignoresSafeArea()
                .onTapGesture { withAnimation { controls.toggle() }; touched = .now }
                .gesture(DragGesture(minimumDistance: 30).onEnded { g in
                    let d = g.translation
                    if abs(d.height) > 70, abs(d.height) > abs(d.width) * 1.5 { change(d.height < 0 ? 1 : -1) }
                })
            if controls || tv.noise { bar.transition(.opacity) }
        }
        .environment(\.colorScheme, .dark).foregroundStyle(.white)
        .statusBarHidden(!controls).persistentSystemOverlays(controls ? .automatic : .hidden)
        .sensoryFeedback(.selection, trigger: tv.index)
        .onAppear { tv.tune(first, now: true) }
        .onDisappear { left(tv.index); tv.off() }
        .onChange(of: phase) { old, now in if now == .active, old != .active, !tv.noise, !tv.paused { tv.tune(tv.index, now: true) } }
        .task(id: touched) { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { withAnimation { controls = false } } }
    }

    private func change(_ by: Int) { controls = true; touched = .now; tv.tune(tv.index + by) }

    private var snow: some View {
        ZStack {
            TVStatic().ignoresSafeArea()
            VStack(alignment: .trailing, spacing: 6) {
                Text(String(format: "%02d", tv.channel.number)).font(.system(size: 76, weight: .heavy, design: .monospaced))
                Text(tv.channel.name).font(.system(size: 24, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(Color(hex: 0x5dff8a)).shadow(color: Color(hex: 0x17c34a), radius: 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 70).padding(.trailing, 26)
            if !tv.signal {
                VStack(spacing: 6) { Text("No signal").font(.title2.bold()); Text("This channel isn't answering. Try another.").font(.subheadline) }
                    .padding(22).background(.black.opacity(0.7), in: .rect(cornerRadius: 18))
            }
        }
    }

    private var bar: some View {
        VStack {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 30, height: 30) }.glassButton().buttonBorderShape(.circle).accessibilityLabel("Turn off")
                Spacer()
            }
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("LIVE").font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 3).background(.red, in: .rect(cornerRadius: 5))
                        Text(String(format: "%02d  %@", tv.channel.number, tv.channel.name)).font(.system(.headline))
                    }
                    if let s = tv.slot { Text("\(TVSchedule.name(s.item)), until \(TVSchedule.clock(s.end))").font(.system(.subheadline)).lineLimit(2) }
                }
                HStack(spacing: 10) {
                    Button { change(1) } label: { Image(systemName: "chevron.up").frame(width: 28, height: 28) }.accessibilityLabel("Channel up")
                    Button { change(-1) } label: { Image(systemName: "chevron.down").frame(width: 28, height: 28) }.accessibilityLabel("Channel down")
                    Button { touched = .now; tv.toggle() } label: { Image(systemName: tv.paused ? "play.fill" : "pause.fill").frame(width: 28, height: 28) }.accessibilityLabel(tv.paused ? "Play" : "Pause")
                    Spacer()
                    if let s = tv.slot {
                        Button("Start from the beginning") { tv.off(); dismiss(); Task { try? await Task.sleep(for: .milliseconds(700)); VideoPlayer.shared.play(s.item, from: 0) } }.font(.system(.footnote, weight: .semibold))
                    }
                }.glassButton()
            }
        }
        .padding(18)
        .background { LinearGradient(colors: [.black.opacity(0.5), .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false) }
    }
}

/// What an old set shows between channels.
struct TVStatic: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: still)) { time in
            Canvas(opaque: true) { c, size in
                if let image = Self.frame(Int(time.date.timeIntervalSinceReferenceDate * 20)) { c.draw(Image(decorative: image, scale: 1).interpolation(.none), in: CGRect(origin: .zero, size: size)) }
            }
        }.opacity(0.55).background(.black).accessibilityHidden(true)
    }
    private static func frame(_ seed: Int) -> CGImage? {
        var dice = Dice(seed)
        let w = 96, h = 160
        let grey = Data((0..<w * h).map { _ in UInt8(truncatingIfNeeded: dice.next() >> 20) / 4 * 3 })
        guard let data = CGDataProvider(data: grey as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

struct PictureView: UIViewRepresentable {
    let player: AVPlayer
    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var picture: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Screen {
        let v = Screen()
        v.picture.player = player
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: Screen, context: Context) {}
}
