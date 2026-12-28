import AVKit
import Observation
import SwiftUI

/// What the server says about a room. See server/together.py.
struct PartyRoom: Decodable {
    struct Film: Decodable, Hashable { var id: String; var title: String; var sub: String; var dur: Double }
    /// "At server time `at`, the film is at `pos`." While `wait` is set, everyone is still loading.
    struct Timeline: Decodable { var playing: Bool; var pos: Double; var at: Double; var wait: Bool; var seq: Int; var by: String }
    struct Person: Decodable, Identifiable { var id: String; var name: String; var me: Bool; var gap: Double?; var waiting: Bool }
    struct Reaction: Decodable { var n: Int; var emoji: String; var name: String }
    var ver: Int
    var code: String
    var item: Film
    var st: Timeline
    var people: [Person]
    var fun: [Reaction]
}

/// A room anyone signed in could join.
struct OpenRoom: Decodable, Hashable { var code: String; var item: PartyRoom.Film; var idle: Bool; var people: [String] }

/// Watch together: keeps this phone's film on the same moment as everyone else's, in the app or on the website.
/// The rules and most of the numbers are the website's (`tgTick` in index.html): change both together.
@MainActor @Observable
final class Together {
    static let shared = Together()
    static let emoji = ["😂", "😱", "❤️", "🔥", "😭", "👏", "💀", "🍿"]

    struct Note: Identifiable { let id = UUID(); var text: String }
    struct Bubble: Identifiable { let id = UUID(); var emoji: String; var name: String; var x = Double.random(in: 0.04...0.24) }
    private struct Closed: Error {}
    private struct Refusal: Decodable { var error: String? }
    private struct Jump { var to: Double; var began: Double; var ready: Double?; var timed = false }

    private(set) var room: PartyRoom?
    private(set) var rooms: [OpenRoom] = []
    private(set) var notes: [Note] = []
    private(set) var floats: [Bubble] = []
    /// True while a room is being made or joined.
    private(set) var entering = false
    private var hidden: [String: Double] = [:]
    /// The button over the film comes and goes with a tap, like Apple's controls.
    private(set) var barShown = false { didSet { bar?.isUserInteractionEnabled = barShown || panel } }
    var panel = false { didSet { bar?.isUserInteractionEnabled = barShown || panel; if !panel { poke() } } }
    @ObservationIgnored weak var bar: UIView?

    @ObservationIgnored private let jf = Jellyfin.shared
    private var video: VideoPlayer { .shared }
    private var player: AVPlayer { VideoPlayer.shared.player }
    @ObservationIgnored private let run = String(UUID().uuidString.lowercased().prefix(6))
    @ObservationIgnored private var jobs: [Task<Void, Never>] = []
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var owner: Account?
    @ObservationIgnored private var choice: (id: String, choice: VideoPlayer.Choice)?
    @ObservationIgnored private var opening: String?
    @ObservationIgnored private var funSeen = 0

    // The server's clock
    @ObservationIgnored private var samples: [(rtt: Double, offset: Double, at: Double)] = []
    @ObservationIgnored private var offset = 0.0
    @ObservationIgnored private var rtt = 0.0

    // Where this player is, and what it is doing about it
    @ObservationIgnored private var wantsPlay = false
    @ObservationIgnored private var fresh = false
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var busy = false
    /// Every change of speed costs Apple's player a moment, so one speed is held until the gap is closed. `aim` is how far to
    /// overshoot to end up in step again; it is learned.
    @ObservationIgnored private var nudge = 0.0
    @ObservationIgnored private var nudgedAt = 0.0
    @ObservationIgnored private var aim = 0.0
    @ObservationIgnored private var learning = false
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var posed = -1
    @ObservationIgnored private var readySeq = -1
    @ObservationIgnored private var seekCount = 0
    @ObservationIgnored private var startAt = 0.0
    @ObservationIgnored private var began = 0.0
    @ObservationIgnored private var lastJump = 0.0
    @ObservationIgnored private var stalledAt = 0.0
    @ObservationIgnored private var pausedAt = 0.0
    @ObservationIgnored private var touchedAt = 0.0
    @ObservationIgnored private var lead = 0.9
    @ObservationIgnored private var lag = 0.03
    @ObservationIgnored private var gaps: [Double] = []
    @ObservationIgnored private(set) var gap: Double?
    @ObservationIgnored private var jump: Jump?
    @ObservationIgnored private var start: Task<Void, Never>?
    @ObservationIgnored private var seen: (t: Double, at: Double)?

    /// Long polls stay open for 20 seconds, so they get their own connections.
    @ObservationIgnored private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { Together.shared.interrupted = began; Together.shared.systemPaused() }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Together.shared.putAway() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Together.shared.interrupted = false; Together.shared.systemPaused() }
        }
    }

    // MARK: Talking to the server

    /// Keeps counting while the phone sleeps, unlike most clocks here.
    private func clock() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
    private func serverNow() -> Double { clock() + offset }
    /// Each sign-in on each phone is a viewer of its own.
    private var dev: String { (jf.me?.device ?? "mq-ios") + "-" + run }

    private func call<T: Decodable>(_ path: String, _ values: [String: Any?] = [:], body: [String: Any]? = nil, timeout: TimeInterval = 12) async throws -> T {
        var body = body
        body?["dev"] = dev
        guard let request = jf.serviceRequest(path, values, method: body == nil ? "GET" : "POST", body: body, timeout: timeout) else { throw Problem("Sign in first.") }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 410 { throw Closed() }
        guard (200..<300).contains(status) else {
            throw Problem((try? JSONDecoder().decode(Refusal.self, from: data))?.error ?? "Watch together isn't answering right now.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Works out the server's clock from the quickest round trips: those have the least room for error.
    private func ping(_ times: Int) async {
        struct Answer: Decodable { var now: Double }
        for _ in 0..<times {
            let a = clock()
            guard let answer: Answer = try? await call("/together/time", timeout: 6) else { break }
            let b = clock()
            samples.append((b - a, answer.now - (a + b) / 2, b))
        }
        let now = clock()
        samples = samples.filter { now - $0.at < 300 }.suffix(40)
        let quick = samples.sorted { $0.rtt < $1.rtt }
        guard let first = quick.first else { return }
        let best = quick.filter { $0.rtt <= first.rtt * 1.4 + 0.004 }.prefix(3)
        rtt = first.rtt
        offset = best.map(\.offset).reduce(0, +) / Double(best.count)
    }

    private func act(_ body: [String: Any]) async {
        guard let room else { return }
        do {
            let answer: PartyRoom = try await call("/together/act", body: ["code": room.code, "rtt": rtt].merging(body) { $1 })
            apply(answer)
        } catch {
            if !Task.isCancelled, body["do"] as? String != "beat", !(error is Closed) { note("Couldn't reach the room") }
        }
    }

    /// Something the person did. The room is left to answer before this player is moved again.
    private func press(_ body: [String: Any]) {
        busy = true
        Task { await act(body); busy = false }
    }

    // MARK: Coming and going

    private static func card(_ it: Item) -> [String: Any] {
        let episode = it.type == "Episode"
        return ["id": it.id, "title": episode ? it.seriesName ?? it.title : it.title,
                "sub": episode ? "\(it.episodeCode) · \(it.title)" : it.productionYear.map(String.init) ?? "", "dur": it.seconds]
    }

    func openRoom(_ id: String) -> OpenRoom? { rooms.last { $0.item.id == id } }

    /// Opens a room on a title, or joins the one that is already watching it. In a room already, it takes the room along.
    func begin(_ item: Item, choice picked: VideoPlayer.Choice = .init()) {
        if room != nil { video.play(item, choice: picked); return }
        attempt {
            var item = item
            if item.type == "Series" || item.type == "Season" { item = try await self.jf.item(self.video.nextEpisode(of: item.type == "Season" ? item.seriesId ?? item.id : item.id).id) }
            self.choice = (item.id, picked)
            let here = self.video.film?.id == item.id
            if !here, let open = self.openRoom(item.id) { try await self.enter(open.code); return }
            await self.ping(5)
            let t = self.player.currentTime().seconds
            let made: PartyRoom = try await self.call("/together/create", body: [
                "item": Self.card(item), "rtt": self.rtt, "pos": here && t.isFinite ? max(0, t) : item.resumeSeconds, "playing": here ? self.player.rate != 0 : true])
            self.enter(made)
            if here { self.panel = true }
        }
    }

    func join(_ code: String) {
        if room?.code == code { return }
        attempt { try await self.enter(code) }
    }

    private func attempt(_ work: @escaping @MainActor () async throws -> Void) {
        guard !entering else { return }
        entering = true
        Task {
            do { try await work() } catch {
                let text = error is Closed ? "That room has closed." : error.localizedDescription
                if video.film == nil { video.problem = text } else { note(text) }
            }
            entering = false
        }
    }

    private func enter(_ code: String) async throws {
        leave()
        await ping(6)
        let joined: PartyRoom = try await call("/together/join", body: ["code": code, "rtt": rtt])
        enter(joined)
    }

    private func enter(_ r: PartyRoom) {
        MusicPlayer.shared.pause()
        owner = jf.me
        room = r
        funSeen = r.fun.map(\.n).max() ?? 0
        (posed, readySeq, gaps, gap, jump, busy) = (-1, -1, [], nil, nil, false)
        (startAt, lastJump, stalledAt, touchedAt, pausedAt) = (0, 0, 0, 0, 0)
        player.defaultRate = 1
        video.showSpeeds()
        jobs = [
            Task { await listen() },
            Task { while !Task.isCancelled { tick(); try? await Task.sleep(for: .milliseconds(100), tolerance: .milliseconds(10)) } },
            Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); if Task.isCancelled { return }; await ping(1); await act(["do": "beat", "gap": gap ?? NSNull()]) } },
        ]
        if video.film?.id == r.item.id, !video.opening { placed() } else { openFilm() }
        poke()
    }

    func leave() {
        guard let room else { return }
        let body: [String: Any] = ["code": room.code]
        struct Answer: Decodable {}
        Task { let _: Answer? = try? await call("/together/leave", body: body) }
        hide([room.code])
        jobs.forEach { $0.cancel() }
        start?.cancel()
        jobs = []
        self.room = nil
        jump = nil
        opening = nil
        panel = false
        notes = []
        if video.film != nil, !video.opening { player.rate = room.st.playing ? 1 : 0 }
        video.showSpeeds()
    }

    /// Picking something else takes the room along. False when there is no room to take.
    func take(_ item: Item, from start: Double) async -> Bool {
        guard let room, room.item.id != item.id else { return false }
        await act(["do": "item", "item": Self.card(item), "from": room.item.id, "pos": start])
        return true
    }

    func react(_ emoji: String) { Task { await act(["do": "react", "emoji": emoji]) } }

    var link: URL? { room.flatMap { URL(string: jf.host + "/#/together/" + $0.code) } }

    private func listen() async {
        var fails = 0
        while !Task.isCancelled, let now = room {
            do {
                let answer: PartyRoom = try await call("/together/poll", ["dev": dev, "code": now.code, "ver": now.ver], timeout: 35)
                if Task.isCancelled { return }
                fails = 0
                apply(answer)
            } catch {
                if Task.isCancelled { return }
                if error is Closed, await comeBack() { continue }
                if Task.isCancelled { return }
                fails += 1
                if fails == 3 { note("Reconnecting…") }
                try? await Task.sleep(for: .seconds(min(8, fails)))
            }
        }
    }

    /// The service restarted, or this phone was away too long: step back in, and bring the room along if it's gone.
    private func comeBack() async -> Bool {
        guard let was = room else { return false }
        await ping(5)
        // On your own, carry on from where you stopped. Otherwise go to where the others will be by now.
        let t = player.currentTime().seconds
        let pos = was.people.count < 2 && video.film?.id == was.item.id && t.isFinite ? max(0, t) : expected(was, serverNow())
        let item: [String: Any] = ["id": was.item.id, "title": was.item.title, "sub": was.item.sub, "dur": was.item.dur]
        guard let answer: PartyRoom = try? await call("/together/join", body: ["code": was.code, "rtt": rtt, "revive": ["item": item, "pos": pos, "playing": was.st.playing] as [String: Any]]),
              room?.code == was.code else { return false }
        room?.ver = -1
        posed = -1
        readySeq = -1
        fresh = true
        apply(answer)
        return true
    }

    private func apply(_ r: PartyRoom) {
        guard let old = room, old.code == r.code, r.ver >= old.ver else { return }
        room = r
        if old.st.seq != r.st.seq {
            jump = nil
            start?.cancel()
            startAt = 0
            if !r.st.by.isEmpty, r.st.by != jf.me?.userName, r.st.playing != old.st.playing, r.people.count > 1 { note("\(r.st.by) \(r.st.playing ? "pressed play" : "paused")") }
        }
        for f in r.fun where f.n > funSeen { funSeen = f.n; float(f) }
        for p in r.people where !old.people.contains(where: { $0.id == p.id }) { note(p.name + " joined") }
        for p in old.people where !r.people.contains(where: { $0.id == p.id }) { note(p.name + " left") }
        if video.film?.id != r.item.id, opening != r.item.id { openFilm() }
        tick()
    }

    private func openFilm() {
        guard let room else { return }
        let id = room.item.id
        opening = id
        Task {
            if video.opening { video.cancelOpening(); await video.settled() }
            guard self.room?.item.id == id, opening == id else { return }
            if video.film?.id != id {
                let end = room.item.dur > 10 ? room.item.dur - 5 : .infinity
                video.play(Item(id: id), from: min(end, expected(self.room ?? room, serverNow())), choice: choice?.id == id ? choice!.choice : .init(), together: true)
                await video.settled()
            }
            guard self.room?.item.id == id, opening == id else { return }
            opening = nil
            if video.film?.id != id { video.close(); leave() } // the reason, if there is one, is already on screen
        }
    }

    /// A film has just been put in the player and is standing still.
    func placed() {
        fresh = true
        wantsPlay = player.rate != 0
        posed = -1
        gaps = []
        lastJump = 0
        seen = nil
        jump = nil
        startAt = 0
        seeking = false
        tick()
    }

    // MARK: Staying together

    private func expected(_ r: PartyRoom, _ now: Double) -> Double { r.st.pos + (r.st.playing && !r.st.wait ? max(0, now - r.st.at) : 0) }

    private func hold() {
        wantsPlay = false
        nudge = 0
        learning = false
        if player.rate != 0 { player.rate = 0 }
    }

    private func go() {
        wantsPlay = true
        began = clock()
        nudge = 0
        learning = false
        gaps = []
        player.rate = 1
    }

    private func move(to t: Double) {
        seekCount += 1
        let mine = seekCount
        seeking = true
        seen = nil
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                let me = Together.shared
                guard mine == me.seekCount, me.room != nil else { return }
                me.seeking = false
                me.seen = nil
                if !finished { me.touchedAt = me.clock() } // the person skipped while this was on its way
                me.tick()
            }
        }
    }

    /// Calls and putting the app away pause the film without anyone pressing pause.
    private func systemPaused() {
        pausedAt = 0
        if room != nil, player.rate == 0 { wantsPlay = false }
    }

    private func putAway() {
        guard let room, !video.inPicture else { return }
        // Nobody else is watching, so keep the place instead of running on without you.
        if room.people.count < 2, room.st.playing, !room.st.wait, jump == nil, !video.opening {
            wantsPlay = false
            press(["do": "pause", "pos": max(0, player.currentTime().seconds)])
        }
    }

    /// Apple's player has its own buttons, so a press is noticed by what it does to the film.
    private func pressed(at t: Double, end: Double, _ s: PartyRoom.Timeline) -> Bool {
        let now = clock(), away = UIApplication.shared.applicationState == .background && !video.inPicture
        if seeking { seen = nil; return false }
        if let seen, t - seen.t < -0.6 || t - seen.t > (now - seen.at) * 1.2 + 0.6 { touchedAt = now }
        seen = (t, now)
        if player.rate != 0 { interrupted = false }
        if interrupted || away { systemPaused(); return true }
        if touchedAt > 0 {
            // The player stands still while a finger is on the bar: wait for it to let go.
            if now - touchedAt < (player.rate == 0 && s.playing ? 1.2 : 0.4) { return true }
            touchedAt = 0
            press(["do": "seek", "pos": t])
            return true
        }
        if s.playing, !s.wait, wantsPlay, player.rate == 0, t < end - 0.5 {
            if pausedAt == 0 { pausedAt = now }
            if now - pausedAt > 0.25 { pausedAt = 0; wantsPlay = false; press(["do": "pause", "pos": t]) }
            return true
        }
        pausedAt = 0
        if !s.playing, !wantsPlay, player.rate != 0, posed == s.seq { wantsPlay = true; press(["do": "play"]); return true }
        return false
    }

    /// Runs ten times a second: compares where this player is with where the room is, and closes the difference.
    private func tick() {
        guard let room, video.film?.id == room.item.id, !video.opening, let media = player.currentItem, media.status == .readyToPlay else { seen = nil; return }
        let s = room.st, now = serverNow(), t = player.currentTime().seconds, length = media.duration.seconds
        guard t.isFinite else { return }
        let end = length.isFinite && length > 0 ? length : .infinity
        if busy { seen = nil; return }
        if pressed(at: t, end: end, s) { return }
        let ready = !seeking && (media.isPlaybackLikelyToKeepUp || media.isPlaybackBufferFull)

        if !s.playing || s.wait {
            hold()
            jump = nil
            gap = nil
            if posed != s.seq { posed = s.seq; if abs(t - s.pos) > 0.015 { move(to: s.pos); return } }
            if s.wait, ready, readySeq != s.seq { readySeq = s.seq; Task { await act(["do": "ready", "seq": s.seq]) } }
            return
        }
        if posed != s.seq, s.at > now, abs(t - s.pos) > 0.015 { hold(); move(to: s.pos) }
        posed = s.seq
        if now < s.at { // a start is coming: be in place and go exactly on time
            if startAt != s.at { startAt = s.at; hold(); later(s.at - now - lag) { $0.go() } }
            return
        }
        let want = expected(room, now)
        if want >= end - 0.3 { if player.rate == 0, t < end - 0.1 { go() }; return } // let it run out
        let moment = clock()
        if let j = jump { // sitting on a frame ahead of the room until the room gets there
            if !ready { if moment - j.began > 15 { jump = nil }; return }
            let took = j.ready ?? moment - j.began
            jump?.ready = took
            let late = want - j.to
            if late < -lag {
                if !j.timed { jump?.timed = true; later(-late - lag) { if $0.jump != nil { $0.jump = nil; $0.go() } } }
                return
            }
            lead = late > 0.6 ? min(10, lead + late + 0.4) : min(10, max(0.4, took * 1.3 + 0.25))
            jump = nil
            if late <= 0.6 { go(); return }
        }
        if player.rate != 0, player.timeControlStatus != .playing || seeking { // ran dry
            if stalledAt == 0 { stalledAt = now }
            gap = nil
            if now - stalledAt > 2.5 { stalledAt = now + 20; Task { await act(["do": "stall", "pos": t]) } }
            return
        }
        stalledAt = 0
        let d = t - want
        // Someone who has only just arrived is placed exactly; after that a jump is the last resort.
        if abs(d) > (fresh ? 0.1 : 0.8) || player.rate == 0 && abs(d) > 0.25 {
            if moment - lastJump < 0.4 { return }
            (lastJump, fresh) = (moment, false)
            gaps = []
            hold()
            let to = min(want + lead, end - 0.2)
            jump = Jump(to: to, began: moment)
            move(to: to)
            return
        }
        if player.rate == 0 { go(); return }
        wantsPlay = true
        // Small differences: run a touch faster or slower until they're gone.
        gaps = (gaps + [d]).suffix(5)
        let middle = gaps.sorted()[gaps.count / 2]
        gap = middle
        if began > 0, moment - began > 0.45 { // learn how long this phone takes to get going
            lag = min(0.35, max(0, lag - middle * 0.6))
            began = 0
        }
        fresh = false
        if nudge != 0 {
            guard (middle - aim) * nudge >= 0 || moment - nudgedAt > 12 else { return }
            nudge = 0
            nudgedAt = moment
            learning = true
            gaps = []
            player.rate = 1
        } else if gaps.count == 5, began == 0, moment - nudgedAt > 1 {
            if learning { learning = false; aim = max(-0.15, min(0.15, aim - middle * 0.7)) }
            if abs(middle) > 0.025 {
                let off = aim - middle
                nudge = (off > 0 ? 1 : -1) * max(0.03, min(0.08, abs(off) * 0.6))
                nudgedAt = moment
                player.rate = Float(1 + nudge)
            } else if player.rate != 1 { player.rate = 1 }
        }
    }

    private func later(_ seconds: Double, _ work: @escaping @MainActor (Together) -> Void) {
        start?.cancel()
        start = Task {
            try? await Task.sleep(for: .seconds(max(0, seconds)), tolerance: .zero)
            if !Task.isCancelled, room != nil, !seeking, !busy { work(self) }
        }
    }

    // MARK: Invites

    /// Keeps the list of open rooms fresh while the app is in use. It only listens: the app doesn't show up in the website's remote control.
    func watchRooms() async {
        struct Answer: Decodable { var ver: Int; var rooms: [OpenRoom]?; var roomsVer: Int? }
        if room != nil, owner != jf.me { video.close(); leave() }
        guard let me = jf.me else { rooms = []; return }
        hidden = (UserDefaults.standard.dictionary(forKey: "tgHide:" + me.userId) as? [String: Double] ?? [:]).filter { Date.now.timeIntervalSince1970 - $0.value < 12 * 3600 }
        var ver = -1, roomsVer = -1, fails = 0
        while !Task.isCancelled {
            do {
                let answer: Answer = try await call("/remote/poll", ["dev": dev, "ver": ver, "rooms": roomsVer], timeout: 35)
                fails = 0
                ver = answer.ver
                if let list = answer.rooms { rooms = list; roomsVer = answer.roomsVer ?? roomsVer }
            } catch {
                if Task.isCancelled { return }
                fails += 1
                if fails > 2 { rooms = [] }
                try? await Task.sleep(for: .seconds(min(60, 3 * fails)))
            }
        }
    }

    private static func keys(_ r: OpenRoom) -> [String] { r.people.map { r.item.id + "|" + $0 } }

    /// The page with the open rooms is on screen, which says it all already.
    var listing = false

    /// The newest room worth asking about: never a forgotten one, your own, or one you closed.
    var invite: OpenRoom? {
        guard room == nil, !entering, !listing else { return nil }
        return rooms.last { r in
            !r.idle && !r.people.contains(jf.me?.userName ?? "") && hidden[r.code] == nil && !Self.keys(r).allSatisfy { hidden[$0] != nil }
        }
    }

    func dismiss(_ r: OpenRoom) { hide([r.code] + Self.keys(r)) }

    private func hide(_ keys: [String]) {
        for key in keys { hidden[key] = Date.now.timeIntervalSince1970 }
        if let owner = jf.me { UserDefaults.standard.set(hidden, forKey: "tgHide:" + owner.userId) }
    }

    // MARK: What people see over the film

    func poke() {
        barShown = true
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, !UIAccessibility.isVoiceOverRunning { barShown = false }
        }
    }

    private func note(_ text: String) {
        let n = Note(text: text)
        notes = (notes + [n]).suffix(4)
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: text) }
        Task { try? await Task.sleep(for: .seconds(3.5)); notes.removeAll { $0.id == n.id } }
    }

    private func float(_ r: PartyRoom.Reaction) {
        let f = Bubble(emoji: r.emoji, name: r.name)
        floats = (floats + [f]).suffix(20)
        Task { try? await Task.sleep(for: .seconds(3.6)); floats.removeAll { $0.id == f.id } }
    }

    #if DEBUG
    /// Goes through a whole evening with the pretend friend from tests/mock.py. Presses go straight to the player, as Apple's buttons do.
    func rehearse(_ part: String) async {
        func check(_ name: String, _ ok: Bool) { NSLog("TOGETHER %@ %@: at %.2f, room %@", ok ? "ok" : "FAILED", name, player.currentTime().seconds, String(describing: room?.st)) }
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        let watch = Task { while !Task.isCancelled { await pause(1); NSLog("TOGETHER gap %@ rate %.3f at %.2f with %@", gap.map { String(format: "%.0f ms", $0 * 1000) } ?? "-", player.rate, player.currentTime().seconds, room?.people.map(\.name).joined(separator: ", ") ?? "nobody") } }
        defer { watch.cancel() }
        func close() -> Bool { abs(gap ?? 9) < 0.05 }
        func together() -> Bool { room?.people.count == 2 }
        if part == "join" {
            for _ in 0..<40 where rooms.isEmpty { await pause(0.5) }
            check("an invite arrives", invite != nil)
            if let r = invite { join(r.code) }
            await pause(20)
            check("joining a film that is already on", close() && room?.people.count == 2)
            return
        }
        guard let film = try? await jf.item("m2") else { return }
        begin(film)
        for _ in 0..<80 where (room?.people.count ?? 0) < 2 { await pause(0.5) }
        check("a friend joins", room?.people.count == 2)
        await pause(6)
        check("playing together", together() && close() && room?.st.playing == true)
        for _ in 0..<40 where room?.st.playing != false { await pause(0.5) }
        await pause(1)
        check("the friend pauses", together() && room?.st.by == "Robin" && player.rate == 0 && abs(player.currentTime().seconds - (room?.st.pos ?? -9)) < 0.1)
        for _ in 0..<40 where room?.st.playing != true { await pause(0.5) }
        await pause(5)
        check("the friend plays", together() && room?.st.by == "Robin" && close())
        for _ in 0..<40 where expected(room!, serverNow()) < 40 { await pause(0.5) }
        await pause(6)
        check("the friend skips", together() && room?.st.by == "Robin" && close() && player.currentTime().seconds > 40)
        player.pause()
        await pause(3)
        check("this phone pauses", room?.st.by == "Tester" && room?.st.playing == false && player.rate == 0)
        player.play()
        await pause(5)
        check("this phone plays", room?.st.playing == true && close())
        await player.seek(to: CMTime(seconds: 20, preferredTimescale: 600))
        await pause(6)
        check("this phone skips", (room?.st.pos ?? 0) < 25 && player.currentTime().seconds < 35 && close())
        react("🍿")
        panel = true
        await pause(8)
        if let next = try? await jf.item("m1") { video.play(next) }
        await pause(14)
        check("the next film, converted", together() && room?.item.id == "m1" && video.film?.id == "m1" && close())
        let came = together()
        for _ in 0..<80 where (room?.people.count ?? 0) > 1 { await pause(0.5) }
        check("the friend leaves", came && room?.people.count == 1)
        video.close()
        await pause(1)
        check("closing the film leaves the room", room == nil)
    }
    #endif
}
