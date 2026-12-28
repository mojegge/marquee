import AVFoundation
import SwiftUI

/// Extra things to do with your films, shows and music, as on the website.
enum Fun: String, CaseIterable, Identifiable {
    case tv, visuals, sing, sound, quiz, match, crate
    var id: String { rawValue }
    var title: String { switch self { case .tv: "Marquee TV"; case .visuals: "Visuals"; case .sing: "Sing along"; case .sound: "Sound lab"; case .quiz: "Guess the song"; case .match: "Movie match"; case .crate: "Film crate" } }
    var line: String {
        switch self {
        case .tv: "Live channels from your library"
        case .visuals: "Trippy pictures that move to the music"
        case .sing: "Big words, quieter vocals"
        case .sound: "Slowed, sped up, 8D and more"
        case .quiz: "Ten songs, beat the clock"
        case .match: "Swipe on two phones, see what you both want"
        case .crate: "Crack one open, watch what drops"
        }
    }
    var icon: String { switch self { case .tv: "tv.fill"; case .visuals: "sparkles"; case .sing: "music.microphone"; case .sound: "slider.horizontal.3"; case .quiz: "questionmark.bubble.fill"; case .match: "heart.fill"; case .crate: "shippingbox.fill" } }
    var colours: [Color] {
        switch self {
        case .tv: [Color(hex: 0xe0364f), Color(hex: 0xff8a3c)]
        case .visuals: [Color(hex: 0x5b2be0), Color(hex: 0xe23bc0)]
        case .sing: [Color(hex: 0xd6407f), Color(hex: 0xff9b6a)]
        case .sound: [Color(hex: 0x0a6f8f), Color(hex: 0x22b98a)]
        case .quiz: [Color(hex: 0x1d4ed8), Color(hex: 0x7c5cff)]
        case .match: [Color(hex: 0xb3123f), Color(hex: 0xff5c8a)]
        case .crate: [Color(hex: 0xa15c00), Color(hex: 0xe2a400)]
        }
    }
}

struct FunCard: View {
    let fun: Fun
    var width: CGFloat?
    @State private var show: Fun?
    var body: some View {
        Group {
            // These three play over whatever is on screen; the others are pages.
            if [.visuals, .sing, .sound].contains(fun) { Button { Task { if await Stage.music() { show = fun } } } label: { card } } else { NavigationLink(value: Extra.fun(fun)) { card } }
        }
        .buttonStyle(.plain)
        .modifier(StageDoor(show: $show))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 5) {
            LinearGradient(colors: fun.colours, startPoint: .topLeading, endPoint: .bottomTrailing)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { Image(systemName: fun.icon).font(.system(size: 42)).foregroundStyle(.white).shadow(radius: 6, y: 3) }
                .lookFrame(corner: 12, seed: fun.title.count)
            Text(fun.title).font(.footnote.weight(.semibold))
            Text(fun.line).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
        }.frame(width: width).contentShape(.rect)
    }
}

struct PlaygroundRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RowTitle(title: "Playground", more: .playground)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) { ForEach(Fun.allCases) { FunCard(fun: $0, width: 200) } }.padding(.horizontal, 18).scrollTargetLayout()
            }.scrollTargetBehavior(.viewAligned)
        }
    }
}

struct PlaygroundPage: View {
    var body: some View {
        ScrollView {
            Text("Extra things to do with your films, shows and music.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 300), spacing: 14, alignment: .top)], spacing: 18) { ForEach(Fun.allCases) { FunCard(fun: $0) } }
                .padding(18)
            NavigationLink(value: Extra.together) {
                HStack { Label("Join a Watch together room", systemImage: "person.2.fill"); Spacer(); Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary) }.padding(.vertical, 8).padding(.horizontal, 4)
            }.glassButton().padding(.horizontal, 18).padding(.bottom, 24)
        }.navigationTitle("Playground")
    }
}

struct FunPage: View {
    let fun: Fun
    var body: some View {
        switch fun {
        case .tv: TVGuide()
        case .quiz: QuizPage()
        case .match: MatchLobby()
        case .crate: CratePage()
        default: PlaygroundPage()
        }
    }
}

// MARK: Shared pieces

/// Bits of paper falling once each time `burst` changes.
struct Confetti: View {
    let burst: Int
    @State private var began: Date?
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(paused: began == nil)) { time in
            Canvas { c, size in
                guard let began else { return }
                let t = time.date.timeIntervalSince(began)
                var dice = Dice(burst + 11)
                let colours = [theme.accent, .white, Color(hex: 0x5dd6a0), Color(hex: 0xffd25e)]
                for i in 0..<80 {
                    let x = Double.random(in: 0...size.width, using: &dice), wait = Double.random(in: 0...0.5, using: &dice), fall = Double.random(in: 2...4, using: &dice)
                    let drift = Double.random(in: -110...110, using: &dice), turn = Double.random(in: -12...12, using: &dice)
                    let k = (t - wait) / fall
                    guard k > 0, k < 1 else { continue }
                    var piece = c
                    piece.translateBy(x: x + drift * k, y: -20 + (size.height + 40) * k)
                    piece.rotate(by: .radians(turn * k))
                    piece.fill(Path(CGRect(x: -5, y: -8, width: 10, height: 16)), with: .color(colours[i % colours.count]))
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        .task(id: burst) {
            guard burst > 0, !still else { return }
            began = .now
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { began = nil }
        }
    }
}

@MainActor
enum FilmPool {
    /// Unwatched films, a different handful each time. In the children's home, only little ones' films.
    static func some(_ n: Int) async throws -> [Item] {
        let jf = Jellyfin.shared, all: [Item]
        if jf.look.home == "kids" { all = try await KidsHomeView.all().filter { $0.type == "Movie" && KidsHomeView.level($0) == .little }.shuffled() }
        else {
            all = try await jf.items(["IncludeItemTypes": "Movie", "IsPlayed": false, "SortBy": "Random", "Limit": n + 10, "ImageTypes": "Primary",
                                      "Fields": "Genres,CriticRating,Overview", "EnableImageTypes": "Primary", "EnableTotalRecordCount": false])
        }
        return Array(unique(all).prefix(n))
    }
    /// The same film can be in the library twice.
    static func unique(_ items: [Item]) -> [Item] {
        var seen = Set<String>()
        return items.filter { seen.insert("\($0.title)\($0.productionYear ?? 0)").inserted }
    }
    static func line(_ it: Item) -> String {
        [it.productionYear.map(String.init), it.seconds > 0 ? "\(Int(it.seconds / 60)) min" : nil, it.communityRating.map { String(format: "★ %.1f", $0) }, it.genres?.prefix(2).joined(separator: ", ")]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: Film crate

struct CratePage: View {
    @State private var films: [Item] = []
    @State private var problem: String?
    @State private var busy = false
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if films.isEmpty {
                    Text("One unwatched film from your library, picked by luck. Better ratings are rarer colours.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Image(systemName: "shippingbox.fill").font(.system(size: 96)).foregroundStyle(LinearGradient(colors: Fun.crate.colours, startPoint: .top, endPoint: .bottom)).padding(40).symbolEffect(.pulse, isActive: busy)
                    Button { Task { await fill() } } label: { Text("Open a crate").fontWeight(.semibold).padding(.horizontal, 14).padding(.vertical, 6) }.glassButton(prominent: true).disabled(busy)
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                } else { CrateReel(films: films) { Task { await fill() } }.id(films.map(\.id)) }
            }.padding(18)
        }
        .navigationTitle("Film crate").navigationBarTitleDisplayMode(.inline)
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "spin") { await fill() } }
        #endif
    }

    private func fill() async {
        guard !busy else { return }
        busy = true
        do {
            let l = try await FilmPool.some(40)
            if l.count < 3 { throw Problem("No unwatched films left.") }
            films = l
            problem = nil
        } catch { problem = error.localizedDescription }
        busy = false
    }
}

/// A strip of posters that spins past and stops on one.
struct CrateReel: View {
    let films: [Item]
    var again: (() -> Void)?
    private static let step = 122.0, count = 42, stop = 36

    @State private var strip: [Item] = []
    @State private var landed = false
    @State private var shift = 0.0
    @State private var burst = 0
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.theme) private var theme

    static func rarity(_ it: Item) -> (name: String, colour: Color) {
        switch it.communityRating ?? 0 {
        case 8.3...: ("Legendary", Color(hex: 0xd99a00))
        case 7.6...: ("Epic", Color(hex: 0xa63df0))
        case 7...: ("Rare", Color(hex: 0x2f7bff))
        case 6...: ("Uncommon", Color(hex: 0x1f9d57))
        default: ("Wildcard", Color(hex: 0x6d7480))
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            Color.clear.frame(height: 190)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        HStack(spacing: 10) {
                            ForEach(Array(strip.enumerated()), id: \.offset) { _, it in
                                Artwork(item: it, kind: .poster, width: 260).frame(width: Self.step - 10, height: 158)
                                    .overlay(alignment: .bottom) { Self.rarity(it).colour.frame(height: 7) }.clipShape(.rect(cornerRadius: 10))
                            }
                        }
                        .offset(x: g.size.width / 2 - (Self.step - 10) / 2 + shift, y: 16)
                    }
                }
                .background(theme.panel).clipShape(.rect(cornerRadius: 20))
                .overlay { theme.accent.frame(width: 4).shadow(color: theme.accent, radius: 9) }
                .accessibilityHidden(true)
            if landed, strip.count > Self.stop { prize(strip[Self.stop]) }
        }
        .overlay { Confetti(burst: burst) }
        .sensoryFeedback(.success, trigger: landed) { _, now in now }
        .task { await spin() }
    }

    private func prize(_ film: Item) -> some View {
        let r = Self.rarity(film)
        return VStack(spacing: 12) {
            Artwork(item: film, kind: .poster, width: 500).frame(width: 150, height: 225).clipShape(.rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(r.colour, lineWidth: 4) }.shadow(color: r.colour, radius: 26)
            Text(r.name).font(.subheadline.bold()).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 5).background(r.colour, in: .capsule)
            Text(film.title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(FilmPool.line(film)).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { VideoPlayer.shared.play(film) } label: { Label("Play", systemImage: "play.fill").padding(.vertical, 4) }.glassButton(prominent: true)
                NavigationLink(value: film) { Text("More info").padding(.vertical, 4) }.glassButton()
                Button { if let again { again() } else { Task { await spin() } } } label: { Text(again == nil ? "Again" : "Open another").padding(.vertical, 4) }.glassButton()
            }.fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
        }.transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    private func spin() async {
        guard let win = films.randomElement() else { return }
        var all: [Item] = []
        while all.count < Self.count { all += films.shuffled() }
        all = Array(all.prefix(Self.count))
        all[Self.stop] = win
        landed = false
        shift = 0
        strip = all
        try? await Task.sleep(for: .milliseconds(120))
        let secs = still ? 0.1 : 5.6
        withAnimation(.timingCurve(0.08, 0.72, 0.08, 1, duration: secs)) { shift = -Double(Self.stop) * Self.step + .random(in: -42...42) }
        try? await Task.sleep(for: .seconds(secs + 0.15))
        guard !Task.isCancelled else { return }
        withAnimation(.spring(duration: 0.5, bounce: 0.35)) { landed = true }
        if (win.communityRating ?? 0) >= 7.6 { burst += 1 }
    }
}

// MARK: Movie match

private struct MatchRoom: Decodable {
    struct Person: Decodable { var name: String; var done: Int; var me: Bool }
    var code: String; var items: [String]; var kids: Bool; var people: [Person]; var mine: [String: Bool]; var matches: [String]
}
private struct MatchRooms: Decodable {
    struct Room: Decodable, Identifiable { var code: String; var host: String; var kids: Bool; var id: String { code } }
    var rooms: [Room]
}

@MainActor
private enum MatchAPI {
    struct Gone: Error {}
    private struct Bad: Decodable { var error: String? }
    static func call<T: Decodable>(_ code: String = "", _ body: [String: Any]? = nil) async throws -> T {
        let jf = Jellyfin.shared, dev = jf.me?.device ?? ""
        guard let r = jf.serviceRequest("/match" + (code.isEmpty ? "" : "/" + code), body == nil ? ["dev": dev] : [:], method: body == nil ? "GET" : "POST",
                                        body: body?.merging(["dev": dev]) { a, _ in a }) else { throw Problem("Sign in first.") }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw Gone() }
        guard status == 200 else {
            throw Problem((try? JSONDecoder().decode(Bad.self, from: data).error).map { $0 + "." } ?? "Couldn't reach the game.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

struct MatchLobby: View {
    @State private var rooms: [MatchRooms.Room] = []
    @State private var game: String?
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?
    private let kids = Jellyfin.shared.look.home == "kids"

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text("Everyone swipes the same 20 unwatched films on their own phone. A film you all want is a match.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button { Task { await start() } } label: { Text(busy ? "Picking films…" : "Start a game").fontWeight(.semibold).padding(.horizontal, 14).padding(.vertical, 6) }.glassButton(prominent: true).disabled(busy)
                if !rooms.isEmpty {
                    Text("Waiting for you").font(.title3.bold())
                    ForEach(rooms) { r in Button("Join \(r.host)") { game = r.code }.glassButton() }
                }
                HStack {
                    TextField("Game code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().textFieldStyle(.roundedBorder).frame(maxWidth: 160).onSubmit(join)
                    Button("Join", action: join).glassButton().disabled(code.trimmingCharacters(in: .whitespaces).count != 5)
                }
                if let problem { Text(problem).foregroundStyle(.secondary) }
            }.padding(18).frame(maxWidth: .infinity)
        }
        .navigationTitle("Movie match").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $game) { MatchGame(code: $0).background(LookBackdrop()) }
        .task {
            while !Task.isCancelled {
                if let l: MatchRooms = try? await MatchAPI.call() { rooms = l.rooms.filter { !kids || $0.kids } }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func join() { let c = code.uppercased().filter { $0.isLetter || $0.isNumber }; if c.count == 5 { game = c } }
    private func start() async {
        busy = true
        problem = nil
        do {
            let films = try await FilmPool.some(20)
            guard films.count > 1 else { throw Problem("No unwatched films left to swipe.") }
            let room: MatchRoom = try await MatchAPI.call("", ["items": films.map(\.id), "kids": kids])
            game = room.code
        } catch { problem = error.localizedDescription }
        busy = false
    }
}

struct MatchGame: View {
    let code: String
    @State private var room: MatchRoom?
    @State private var films: [Item] = []
    @State private var votes: [String: Bool] = [:]
    @State private var told = Set<String>()
    @State private var news: String?
    @State private var burst = 0
    @State private var problem: String?
    @State private var fate = false
    @State private var over = false

    private var left: [Item] { films.filter { votes[$0.id] == nil } }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let room {
                    people(room)
                    if left.isEmpty { ending(room) } else { SwipeDeck(films: left, vote: vote).frame(maxWidth: 330).padding(.horizontal, 20) }
                } else if let problem { ContentUnavailableView("Movie match", systemImage: "heart.slash", description: Text(problem)) }
                else { Loading().padding(.top, 160) }
            }.padding(18).frame(maxWidth: .infinity)
        }
        .scrollDisabled(room != nil && !left.isEmpty)
        .navigationTitle("Movie match").navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if let news { Text("It's a match: \(news)").font(.headline).padding(.horizontal, 18).padding(.vertical, 12).glass(in: .capsule).padding(.top, 8).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .overlay { Confetti(burst: burst) }
        .task { await run() }
    }

    private func people(_ room: MatchRoom) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(room.people.enumerated()), id: \.offset) { _, p in
                    Text("\(p.name)\(p.me ? " (you)" : "") · \(p.done)/\(room.items.count)").font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7).background(.quaternary, in: .capsule)
                }
                ShareLink(item: URL(string: Jellyfin.shared.host + "/#/fun/match/" + code) ?? URL(string: "https://example.com")!, message: Text("Pick a film with me. Game code: \(code)")) { Text("Invite · \(code)").font(.footnote.weight(.semibold)) }.glassButton()
            }
        }.scrollClipDisabled()
    }

    @ViewBuilder private func ending(_ room: MatchRoom) -> some View {
        let alone = room.people.count < 2, busy = !alone && room.people.contains { $0.done < films.count }
        let list = alone ? films.filter { votes[$0.id] == true } : films.filter { room.matches.contains($0.id) }
        Text(alone ? "Your yes pile" : list.isEmpty ? (busy ? "Nothing yet" : "No matches this time") : room.people.count > 2 ? "You all want these" : "You both want these").font(.title2.bold())
        if alone || busy { Text(alone ? "Nobody else has joined. Send the invite to compare." : "Still waiting for the others to finish.").foregroundStyle(.secondary) }
        if fate { CrateReel(films: list) } else if list.count > 1 { Button("Pick one for us") { fate = true }.glassButton(prominent: true) }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)], spacing: 16) { ForEach(list) { CardLink(item: $0) } }
    }

    private func run() async {
        if room == nil {
            do {
                let r: MatchRoom = try await MatchAPI.call(code)
                if Jellyfin.shared.look.home == "kids", !r.kids { throw Problem("That game has films for grown-ups.") }
                let found = try await Jellyfin.shared.items(["Ids": r.items.joined(separator: ","), "Fields": "Genres,Overview"])
                films = r.items.compactMap { id in found.first { $0.id == id } }
                votes = r.mine
                told = Set(r.matches)
                room = r
            } catch is MatchAPI.Gone { problem = "That game has finished. Start a new one."; return }
            catch { if !Task.isCancelled { problem = error.localizedDescription }; return }
        }
        while !Task.isCancelled, !over {
            try? await Task.sleep(for: .seconds(2.5))
            do { show(try await MatchAPI.call(code)) } catch is MatchAPI.Gone { over = true } catch {}
        }
    }

    private func vote(_ film: Item, _ yes: Bool) {
        votes[film.id] = yes
        Task {
            for _ in 0..<4 {
                if let r: MatchRoom = try? await MatchAPI.call(code, ["id": film.id, "yes": yes]) { show(r); return }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private func show(_ r: MatchRoom) {
        room = r
        guard let id = r.matches.first(where: { !told.contains($0) }) else { return }
        told.formUnion(r.matches)
        burst += 1
        withAnimation { news = films.first { $0.id == id }?.title ?? "a film" }
        Task { try? await Task.sleep(for: .seconds(4)); withAnimation { news = nil } }
    }
}

/// Swipe right for yes and left for no.
struct SwipeDeck: View {
    let films: [Item]
    let vote: (Item, Bool) -> Void
    @State private var pull = CGSize.zero
    @State private var leaving = false
    @State private var votes = 0

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                ForEach(films.prefix(2).reversed()) { film in
                    let top = film == films.first
                    card(film)
                        .overlay(alignment: .topLeading) { stamp("YES", Color(hex: 0x4be08a), -12).opacity(top ? pull.width / 80 : 0) }
                        .overlay(alignment: .topTrailing) { stamp("NOPE", Color(hex: 0xff6b81), 12).opacity(top ? -pull.width / 80 : 0) }
                        .offset(x: top ? pull.width : 0, y: top ? pull.height * 0.2 : 0)
                        .rotationEffect(.degrees(top ? pull.width / 16 : 0))
                        .scaleEffect(top ? 1 : 0.95)
                        .allowsHitTesting(top)
                }
            }
            .gesture(DragGesture().onChanged { if !leaving { pull = $0.translation } }.onEnded { g in
                if abs(g.translation.width) > 85 || abs(g.predictedEndTranslation.width) > 260 { go(g.translation.width > 0) } else { withAnimation(.spring) { pull = .zero } }
            })
            HStack(spacing: 34) {
                Button { go(false) } label: { Image(systemName: "xmark").font(.system(size: 26, weight: .bold)).frame(width: 52, height: 52) }.glassButton().buttonBorderShape(.circle).accessibilityLabel("No")
                Button { go(true) } label: { Image(systemName: "heart.fill").font(.system(size: 26)).frame(width: 52, height: 52) }.glassButton(prominent: true).buttonBorderShape(.circle).accessibilityLabel("Yes")
            }
        }.sensoryFeedback(.impact, trigger: votes)
    }

    private func card(_ film: Item) -> some View {
        Artwork(item: film, kind: .poster, width: 700).aspectRatio(2 / 3, contentMode: .fit)
            .overlay(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) { Text(film.title).font(.title3.bold()); Text(FilmPool.line(film)).font(.footnote) }
                    .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading).padding(16).padding(.top, 50)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(.rect(cornerRadius: 22)).shadow(color: .black.opacity(0.35), radius: 16, y: 10)
            .accessibilityElement(children: .combine)
    }
    private func stamp(_ text: String, _ colour: Color, _ turn: Double) -> some View {
        Text(text).font(.system(size: 32, weight: .black)).foregroundStyle(colour).padding(.horizontal, 14).padding(.vertical, 4)
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(colour, lineWidth: 4) }.rotationEffect(.degrees(turn)).padding(20)
    }

    private func go(_ yes: Bool) {
        guard !leaving, let film = films.first else { return }
        leaving = true
        votes += 1
        withAnimation(.easeIn(duration: 0.24)) { pull = CGSize(width: yes ? 700 : -700, height: pull.height) } completion: {
            pull = .zero
            leaving = false
            vote(film, yes)
        }
    }
}

// MARK: Guess the song

@MainActor @Observable
final class Quiz {
    enum Stage { case start, loading, asking, answer, over, tooFew }
    static let seconds = 15.0, rounds = 10
    private(set) var stage = Stage.start
    private(set) var songs: [Item] = []
    private(set) var number = 0
    private(set) var options: [Item] = []
    private(set) var picked: Item?
    private(set) var score = 0
    private(set) var results: [Bool] = []
    private(set) var left = 1.0
    private(set) var record = false
    var song: Item? { songs.indices.contains(number) ? songs[number] : nil }
    var best: Int { UserDefaults.standard.integer(forKey: bestKey) }
    private var bestKey: String { "quizBest:" + (Jellyfin.shared.me?.userId ?? "") }

    @ObservationIgnored private var everything = false
    @ObservationIgnored private var pool: [Item] = []
    @ObservationIgnored private var bad = Set<Item>()
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var game: Task<Void, Never>?

    func play(everything: Bool? = nil) {
        stop()
        MusicPlayer.shared.pause()
        if let everything { self.everything = everything }
        stage = .loading
        (score, number, results, record) = (0, 0, [], false)
        game = Task { await run() }
    }

    func stop() {
        game?.cancel()
        game = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        stage = .start
    }

    func pick(_ it: Item?) {
        guard stage == .asking, picked == nil, let song else { return }
        picked = it
        let right = it == song
        if right { score += Int((100 - (1 - left) * 70).rounded()) }
        results.append(right)
        stage = .answer
    }

    /// Songs you know if there are enough, otherwise with others from the library.
    static func pool(everything: Bool) async -> [Item] {
        let jf = Jellyfin.shared
        func get(_ o: [String: Any?]) async -> [Item] {
            (try? await jf.items(["IncludeItemTypes": "Audio", "EnableTotalRecordCount": false, "EnableImageTypes": "Primary"].merging(o) { $1 })) ?? []
        }
        let known = everything ? [] : await get(["Filters": "IsPlayed", "SortBy": "PlayCount", "SortOrder": "Descending", "Limit": 250])
        return known.count >= 40 ? known : known + (await get(["SortBy": "Random", "Limit": 250]))
    }

    private func run() async {
        var seen = Set<String>()
        pool = await Self.pool(everything: everything).shuffled().filter { ($0.seconds > 60 || $0.seconds > 5 && Rehearsing.on) && seen.insert($0.title.folded).inserted }
        guard !Task.isCancelled else { return }
        guard pool.count > 4 else { stage = .tooFew; return }
        bad = []
        songs = Array(pool.prefix(Self.rounds))
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        while let song, !Task.isCancelled {
            guard await start(song) else {
                if Task.isCancelled { return }
                // This one won't play: swap it for another.
                bad.insert(song)
                songs.remove(at: number)
                if let more = pool.first(where: { !songs.contains($0) && !bad.contains($0) }) { songs.append(more) }
                continue
            }
            let began = Date.now
            while stage == .asking, !Task.isCancelled {
                left = max(0, 1 - Date.now.timeIntervalSince(began) / Self.seconds)
                if left == 0 { pick(nil) }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            number += 1
        }
        guard !Task.isCancelled else { return }
        player.pause()
        record = score > best
        if record { UserDefaults.standard.set(score, forKey: bestKey) }
        stage = .over
    }

    /// Loads a song somewhere in the middle and waits until it can be heard.
    private func start(_ song: Item) async -> Bool {
        let others = pool.filter { $0 != song }, mates = others.filter { !$0.artistLine.isEmpty && $0.artistLine == song.artistLine }.shuffled().prefix(1)
        var wrong = Array(mates)
        for o in others.shuffled() where wrong.count < 3 && !wrong.contains(o) { wrong.append(o) }
        let all = ([song] + wrong).shuffled(), at = song.seconds * .random(in: 0.25...0.6)
        for original in [false, true] {
            guard let url = Jellyfin.shared.songURL(song, original: original) else { return false }
            let media = AVPlayerItem(url: url)
            player.replaceCurrentItem(with: media)
            await player.seek(to: CMTime(seconds: at, preferredTimescale: 600), toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
            player.play()
            for _ in 0..<150 {
                if Task.isCancelled { return false }
                if media.status == .failed { break }
                if player.timeControlStatus == .playing, media.status == .readyToPlay {
                    (options, picked, left, stage) = (all, nil, 1, .asking)
                    return true
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return false
    }
}

/// True only in the simulator checks, whose made-up songs are a few seconds long.
enum Rehearsing {
    static let on: Bool = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "server")?.hasPrefix("http://127.0.0.1") == true
        #else
        false
        #endif
    }()
}

struct QuizPage: View {
    @State private var quiz = Quiz()
    @State private var burst = 0
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                switch quiz.stage {
                case .start: intro
                case .loading: Loading().padding(.top, 160)
                case .tooFew: ContentUnavailableView("Add a few more songs to play this", systemImage: "music.note")
                case .asking, .answer: round
                case .over: ending
                }
            }.padding(18).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .navigationTitle("Guess the song").navigationBarTitleDisplayMode(.inline)
        .overlay { Confetti(burst: burst) }
        .sensoryFeedback(trigger: quiz.results.count) { _, _ in quiz.results.last.map { $0 ? .success : .error } }
        .onChange(of: quiz.stage) { if quiz.stage == .over, quiz.record { burst += 1 } }
        .onChange(of: phase) { if phase == .background { quiz.stop() } }
        .onDisappear { quiz.stop() }
        #if DEBUG
        .task { if Rehearsing.on, UserDefaults.standard.string(forKey: "go") == "quiz" { quiz.play(everything: true) } }
        #endif
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Text("Ten songs from your library. The faster you tap, the more you score.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            if quiz.best > 0 { Text("Your best: \(quiz.best)").font(.headline) }
            HStack(spacing: 12) {
                Button { quiz.play(everything: false) } label: { Label("Songs I play", systemImage: "play.fill").padding(.vertical, 5) }.glassButton(prominent: true)
                Button { quiz.play(everything: true) } label: { Text("Any song").padding(.vertical, 5) }.glassButton()
            }.fontWeight(.semibold)
        }.padding(.top, 20)
    }

    @ViewBuilder private var round: some View {
        let shown = quiz.stage == .answer
        HStack { Text("\(quiz.number + 1) of \(quiz.songs.count)"); Spacer(); Text("\(quiz.score)").contentTransition(.numericText()) }.font(.headline)
        ZStack {
            if shown, let song = quiz.song { Artwork(item: song, kind: .poster, width: 500).transition(.opacity) }
            else { theme.panel; Image(systemName: "waveform").font(.system(size: 90)).foregroundStyle(.tint).symbolEffect(.variableColor.iterative) }
        }.frame(width: 210, height: 210).clipShape(.rect(cornerRadius: 22)).animation(.default, value: shown)
        ProgressView(value: quiz.left).animation(.linear(duration: 0.05), value: quiz.left).accessibilityHidden(true)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(quiz.options) { o in
                let right = shown && o == quiz.song, wrong = shown && o == quiz.picked && !right
                Button { quiz.pick(o) } label: {
                    VStack(spacing: 3) {
                        Text(o.title).font(.subheadline.bold()).lineLimit(2)
                        Text(o.artistLine).font(.caption).opacity(0.7).lineLimit(1)
                    }
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 62).padding(8)
                    .foregroundStyle(right || wrong ? .white : .primary)
                    .background(right ? Color(hex: 0x1c8c4d) : wrong ? Color(hex: 0xb3243c) : theme.panel, in: .rect(cornerRadius: 16))
                }.buttonStyle(.plain).allowsHitTesting(!shown)
            }
        }
    }

    private var ending: some View {
        VStack(spacing: 16) {
            Text("\(quiz.score)").font(.system(size: 88, weight: .heavy, design: .rounded)).foregroundStyle(.tint)
            Text("\(quiz.results.filter { $0 }.count) of \(quiz.results.count) right. " + (quiz.record ? "New best!" : "Your best is \(quiz.best)."))
            HStack(spacing: 6) { ForEach(Array(quiz.results.enumerated()), id: \.offset) { RoundedRectangle(cornerRadius: 7).fill(Color(hex: $1 ? 0x1c8c4d : 0xb3243c)).frame(width: 22, height: 22) } }.accessibilityHidden(true)
            Button { quiz.play() } label: { Text("Play again").fontWeight(.semibold).padding(.horizontal, 14).padding(.vertical, 6) }.glassButton(prominent: true)
        }.padding(.top, 30)
    }
}
