import SwiftUI

// MARK: Home

struct Shelf: Identifiable {
    var id: String { title }
    let title: String
    var items: [Item]
    var shape: CardShape = .poster
    var plays = false
}

struct Hero: View {
    let items: [Item]
    @State private var start = Int.random(in: 0..<97)
    @Environment(\.theme) private var theme
    /// Fades into the page. Dark writing on a light look also needs the picture paler behind it, and at the top for the clock and the name.
    private var fade: [Gradient.Stop] {
        let page = theme.background
        return theme.light
            ? [.init(color: page.opacity(0.9), location: 0), .init(color: page.opacity(0.72), location: 0.17), .init(color: page.opacity(0), location: 0.3),
               .init(color: page.opacity(0.1), location: 0.42), .init(color: page.opacity(0.82), location: 0.62), .init(color: page, location: 0.88)]
            : [.init(color: page.opacity(0), location: 0.35), .init(color: page.opacity(0.5), location: 0.675), .init(color: page, location: 1)]
    }
    /// The system's dots are white, which can't be seen on a light page.
    private func dots() {
        let all = UIPageControl.appearance()
        all.currentPageIndicatorTintColor = theme.light ? UIColor(theme.accent) : nil
        all.pageIndicatorTintColor = theme.light ? UIColor(theme.accent.opacity(0.3)) : nil
    }

    var body: some View {
        let _ = dots()
        TabView {
            ForEach(Array(items.enumerated()), id: \.element) { n, it in
                Artwork(item: it, kind: .backdrop, width: 1280)
                    .overlay { LinearGradient(stops: fade, startPoint: .top, endPoint: .bottom) }
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 10) {
                            BillboardPal(turn: start + n).frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, -8)
                            Text(it.title).font(.largeTitle.weight(.heavy)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                            Text([it.productionYear.map(String.init), it.officialRating, it.genres?.prefix(2).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote).foregroundStyle(.secondary)
                            HStack(spacing: 12) {
                                Button { VideoPlayer.shared.play(it) } label: { Label("Play", systemImage: "play.fill").padding(.horizontal, 10).padding(.vertical, 4) }.glassButton(prominent: true)
                                NavigationLink(value: it) { Label("Details", systemImage: "info.circle").padding(.vertical, 4) }.glassButton()
                            }.fontWeight(.semibold)
                        }.padding(.horizontal, 24).padding(.bottom, 44)
                    }
            }
        }
        .tabViewStyle(.page)
        .containerRelativeFrame(.vertical) { height, _ in max(360, height * 0.62) }
    }
}

struct ShelvesView<Middle: View>: View {
    let hero: [Item]
    /// The rows above and below the ones in the middle, which look after themselves.
    let first: [Shelf]
    let shelves: [Shelf]
    @ViewBuilder var middle: Middle
    @Environment(\.theme) private var theme

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            if !hero.isEmpty { Hero(items: hero) }
            if let winter = theme.winter { Lights(winter: winter).padding(.vertical, hero.isEmpty ? 0 : -14) }
            ForEach(first) { Row(title: $0.title, items: $0.items, shape: $0.shape, plays: $0.plays) }
            middle
            ForEach(shelves) { Row(title: $0.title, items: $0.items, shape: $0.shape, plays: $0.plays) }
            Parade()
            if let winter = theme.winter { Clearing(winter: winter) }
        }.padding(.bottom, theme.winter == nil ? 24 : 0)
    }
}

struct HomeView: View {
    let go: (Place) -> Void
    @State private var hero: [Item] = []
    @State private var watching: [Shelf] = []
    @State private var more: [Shelf] = []
    @State private var loaded = false
    @State private var started = false
    @State private var problem: String?
    @State private var video = VideoPlayer.shared
    private let jf = Jellyfin.shared

    var body: some View {
        ScrollView {
            if let problem, !loaded { LoadProblem(text: problem) { Task { await load() } } }
            else if !loaded { Loading().padding(.top, 240) }
            else { ShelvesView(hero: hero, first: watching, shelves: more) { PlaygroundRow(); CollectionsRow() } }
        }
        .ignoresSafeArea(edges: hero.isEmpty ? [] : .top)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(AccountButton()).modifier(WordmarkBar())
        .refreshable { await load() }
        // Not tied to the page being in front, so opening a film early doesn't cut the rows short.
        .task { if !started { started = true; Task { await load(); if !loaded { started = false } } } }
        .onChange(of: video.closed) { Task { await loadWatching() } }
    }

    private static let wide: [String: Any?] = ["EnableImageTypes": "Primary,Backdrop,Thumb,Logo", "ImageTypeLimit": 1, "Limit": 16]

    private func loadWatching() async {
        async let resume = try? jf.list("/UserItems/Resume", Self.wide.merging(["MediaTypes": "Video"]) { $1 })
        async let next = try? jf.list("/Shows/NextUp", Self.wide.merging(["EnableResumable": false, "EnableRewatching": false]) { $1 })
        let found = await (resume, next)
        watching = [Shelf(title: "Continue watching", items: found.0 ?? watching.first?.items ?? [], shape: .wide, plays: true),
                    Shelf(title: "Next up", items: found.1 ?? watching.last?.items ?? [], shape: .wide, plays: true)]
    }

    private func load() async {
        do {
            hero = try await jf.items(["IncludeItemTypes": "Movie,Series", "SortBy": "Random", "Limit": 6, "HasOverview": true, "ImageTypes": "Backdrop",
                                       "IsPlayed": false, "Fields": "Overview,Genres", "EnableImageTypes": "Primary,Backdrop,Thumb,Logo"])
            problem = nil
        } catch { if !loaded { problem = error.localizedDescription }; return }
        await loadWatching()
        loaded = true

        // A row at a time, so the server isn't asked for everything at once.
        var rows: [Shelf] = []
        func add(_ title: String, _ shape: CardShape = .poster, _ get: () async throws -> [Item]) async {
            guard !Task.isCancelled, let items = try? await get(), !items.isEmpty, !rows.contains(where: { $0.title == title }) else { return }
            rows.append(Shelf(title: title, items: items, shape: shape))
            if rows.count > more.count { more = rows }
        }
        await add("My list") { try await jf.items(["IncludeItemTypes": "Movie,Series", "Filters": "IsFavorite", "SortBy": "DateCreated", "SortOrder": "Descending", "Limit": 24]) }
        await add("Top 10 films") { try await top("Movie") }
        for view in jf.views where !["music", "playlists"].contains(view.collectionType ?? "") {
            await add("New in \(view.title)") { try await jf.list("/Items/Latest", ["ParentId": view.id, "Limit": 18, "GroupItems": true]) }
        }
        if let seen = try? await jf.items(["IncludeItemTypes": "Movie,Episode", "Filters": "IsPlayed", "SortBy": "DatePlayed", "SortOrder": "Descending", "Limit": 12]).randomElement() {
            await add("Because you watched \(seen.seriesName ?? seen.title)") {
                try await jf.list("/Items/\(seen.seriesId ?? seen.id)/Similar", ["Limit": 20]).filter { $0.userData?.played != true }
            }
        }
        await add("Top 10 shows") { try await top("Series") }
        if let library = jf.views.first(where: { $0.collectionType == "music" }) {
            await add("Your most played songs", .square) { try await jf.items(["IncludeItemTypes": "Audio", "SortBy": "PlayCount", "SortOrder": "Descending", "Filters": "IsPlayed", "Limit": 10]) }
            await add("New music", .square) { try await jf.list("/Items/Latest", ["ParentId": library.id, "Limit": 18, "GroupItems": true]) }
        }
        if let genres = try? await jf.list("/Genres", ["IncludeItemTypes": "Movie,Series", "Recursive": true]) {
            for genre in genres.shuffled().prefix(4) {
                await add(genre.title) { try await jf.items(["IncludeItemTypes": "Movie,Series", "Genres": genre.title, "SortBy": "Random", "Limit": 18]) }
            }
        }
        await add("Libraries", .wide) { jf.views }
        if !Task.isCancelled { more = rows }
    }

    /// Critics and viewers together, as on the website; very new or unreviewed titles have to earn their place.
    private func top(_ type: String) async throws -> [Item] {
        func score(_ it: Item) -> Double { it.criticRating.map { ((it.communityRating ?? 0) * 10 + $0) / 2 } ?? (it.communityRating ?? 0) * 10 - 12 }
        let all = try await jf.items(["IncludeItemTypes": type, "Fields": "CriticRating", "SortBy": "CommunityRating,SortName", "SortOrder": "Descending", "Limit": 120])
        return Array(all.sorted { score($0) > score($1) }.prefix(10))
    }
}

/// Home for people whose account is set to the children's page: only titles that pass the website's age rules.
struct KidsHomeView: View {
    @State private var hero: [Item] = []
    @State private var shelves: [Shelf] = []
    @State private var problem: String?
    @State private var video = VideoPlayer.shared
    private let jf = Jellyfin.shared

    var body: some View {
        ScrollView {
            if let problem, shelves.isEmpty { LoadProblem(text: problem) { Task { await load() } } }
            else if shelves.isEmpty { Loading().padding(.top, 240) }
            else { ShelvesView(hero: hero, first: Array(shelves.prefix(2)), shelves: Array(shelves.dropFirst(2))) { PlaygroundRow(); CollectionsRow() } }
        }
        .ignoresSafeArea(edges: hero.isEmpty ? [] : .top)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(AccountButton()).modifier(WordmarkBar())
        .refreshable { await load() }
        .task { if shelves.isEmpty { await load() } }
        .onChange(of: video.closed) { Task { await load() } }
    }

    enum Level { case little, bigger }
    static func little(_ rating: String) -> Bool {
        rating.range(of: "^(?:(?:GB|UK|IE)-)?(?:U|UC)$|^(?:US-)?(?:G|TV-Y|TV-G)$", options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func level(_ it: Item) -> Level? {
        let genres = Set(it.genres ?? []), rating = (it.officialRating ?? "").trimmingCharacters(in: .whitespaces)
        func has(_ g: String...) -> Bool { !genres.isDisjoint(with: g) }
        func rated(_ pattern: String) -> Bool { rating.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if has("Horror", "Thriller", "War", "Crime") { return nil }
        let little = little(rating)
        let bigger = rated("^(?:(?:GB|UK|IE)-)?PG$|^(?:US-)?(?:PG|TV-Y7|TV-PG)$")
        if little, has("Animation", "Kids", "Children") || has("Family") && !has("Drama", "Biography", "Romance", "History") { return .little }
        if little || bigger {
            if has("Kids", "Children") { return .little }
            if has("Animation"), has("Comedy", "Family"), !has("Drama", "Sci-Fi", "Science Fiction") { return .bigger }
        }
        return nil
    }

    static func all() async throws -> [Item] {
        try await Jellyfin.shared.items(["IncludeItemTypes": "Movie,Series", "Genres": "Animation|Family|Kids|Children", "Fields": "Overview,Genres",
                                         "EnableImageTypes": "Primary,Backdrop,Thumb,Logo"]).filter { level($0) != nil }
    }

    private func load() async {
        do {
            let all = try await Self.all()
            let ids = Set(all.map(\.id))
            func mine(_ items: [Item]?) -> [Item] { (items ?? []).filter { ids.contains($0.seriesId ?? $0.id) } }
            let resume = try? await jf.list("/UserItems/Resume", ["MediaTypes": "Video", "Limit": 40, "EnableImageTypes": "Primary,Backdrop,Thumb"])
            let next = try? await jf.list("/Shows/NextUp", ["Limit": 40, "EnableResumable": false, "EnableImageTypes": "Primary,Backdrop,Thumb"])
            let little = all.filter { Self.level($0) == .little }
            if hero.isEmpty { hero = Array(little.filter { $0.backdropImageTags?.isEmpty == false }.shuffled().prefix(6)) }
            shelves = [
                Shelf(title: "Keep watching", items: mine(resume), shape: .wide, plays: true),
                Shelf(title: "Next one", items: mine(next), shape: .wide, plays: true),
                Shelf(title: "Little shows", items: little.filter { $0.type == "Series" }),
                Shelf(title: "Cosy cartoons", items: little.filter { $0.type == "Movie" && $0.genres?.contains("Animation") == true }),
                Shelf(title: "More films", items: little.filter { $0.type == "Movie" && $0.genres?.contains("Animation") != true }),
                Shelf(title: "When you're a bit bigger", items: all.filter { Self.level($0) == .bigger }),
            ]
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

// MARK: Films and shows

struct LibraryView: View {
    enum Kind { case movies, shows }
    let kind: Kind
    @State private var items: [Item] = []
    @State private var genres: [String] = []
    @State private var sort = "DateCreated"
    @State private var filter = ""
    @State private var genre = ""
    @State private var library = ""
    @State private var done = false
    @State private var busy = false
    @State private var problem: String?
    private let jf = Jellyfin.shared
    private var libraries: [Item] { jf.views.filter { $0.collectionType == (kind == .movies ? "movies" : "tvshows") } }
    private var asked: [String] { [sort, filter, genre, library] }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)], spacing: 16) {
                ForEach(items) { it in CardLink(item: it).onAppear { if it == items.last { Task { await load() } } } }
            }.padding(.horizontal, 18)
            if busy { ProgressView().padding(30) }
            else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else if items.isEmpty, done { ContentUnavailableView("Nothing here", systemImage: "film", description: Text("Try different filters.")).padding(.top, 60) }
        }
        .navigationTitle(kind == .movies ? "Movies" : "Shows")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        Text("Recently added").tag("DateCreated"); Text("Name").tag("SortName"); Text("Release date").tag("PremiereDate")
                        Text("Rating").tag("CommunityRating"); Text("Random").tag("Random")
                    }
                    Picker("Show", selection: $filter) { Text("Everything").tag(""); Text("Unwatched").tag("IsUnplayed"); Text("My list").tag("IsFavorite") }
                    if libraries.count > 1 {
                        Picker("Library", selection: $library) { Text("All libraries").tag(""); ForEach(libraries) { Text($0.title).tag($0.id) } }
                    }
                    Menu("Genre") { Picker("Genre", selection: $genre) { Text("All genres").tag(""); ForEach(genres, id: \.self) { Text($0).tag($0) } } }
                } label: { Image(systemName: "line.3.horizontal.decrease") }.accessibilityLabel("Sort and filter")
            }
        }
        .task(id: asked) { if items.isEmpty || loadedFor != asked { await reload() } }
        .refreshable { await reload() }
    }

    @State private var loadedFor: [String] = []

    private func reload() async {
        items = []
        done = false
        busy = false
        loadedFor = asked
        await load()
        if genres.isEmpty { genres = (try? await jf.list("/Genres", ["IncludeItemTypes": kind == .movies ? "Movie" : "Series", "SortBy": "SortName"]).map(\.title)) ?? [] }
    }

    private func load() async {
        guard !busy, !done else { return }
        busy = true
        let wanted = asked
        do {
            let page = try await jf.items(["IncludeItemTypes": kind == .movies ? "Movie" : "Series", "SortBy": sort, "SortOrder": sort == "SortName" ? "Ascending" : "Descending",
                                           "StartIndex": items.count, "Limit": 60, "Filters": filter, "Genres": genre, "ParentId": library, "EnableImageTypes": "Primary"])
            guard wanted == asked else { return }
            items += page.filter { !items.contains($0) } // random order can repeat a title between pages
            done = page.count < 60
            problem = nil
        } catch { if wanted == asked, !(error is CancellationError), (error as? URLError)?.code != .cancelled { problem = error.localizedDescription } }
        if wanted == asked { busy = false }
    }
}

// MARK: Search

struct SearchView: View {
    @State private var text = UserDefaults.standard.string(forKey: "find") ?? ""
    @State private var ideas: [Item] = []
    @State private var found: [Item] = []
    @State private var episodes: [Item] = []
    @State private var onlineArtists: [Item] = []
    @State private var onlineAlbums: [Item] = []
    @State private var onlineSongs: [Item] = []
    @State private var state = ""
    @State private var onlineFailed = false
    private let jf = Jellyfin.shared
    private var typed: String { text.trimmingCharacters(in: .whitespaces) }
    private var nothing: Bool { [found, episodes, onlineArtists, onlineAlbums, onlineSongs].allSatisfy(\.isEmpty) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if SpotifyList.accepts(text) {
                    SpotifyImportView(link: text).id(text)
                } else if typed.count < 2 {
                    Row(title: "Something you haven't watched", items: ideas)
                } else {
                    CollectionsRow(text: text)
                    Row(title: "Films", items: of("Movie"))
                    Row(title: "Shows", items: of("Series"))
                    Row(title: "Artists", items: of("MusicArtist"), shape: .square)
                    SongSection(title: "Songs", songs: of("Audio")).id("songs " + typed)
                    Row(title: "Albums", items: of("MusicAlbum"), shape: .square)
                    Row(title: "Episodes", items: episodes, shape: .wide, plays: true)
                    Row(title: "Artists online", items: onlineArtists, shape: .square)
                    SongSection(title: "Songs online", songs: onlineSongs).id("online " + typed)
                    Row(title: "Albums online", items: onlineAlbums, shape: .square)
                    if state == "searching" { ProgressView().frame(maxWidth: .infinity) }
                    else if state == "failed", found.isEmpty { LoadProblem(text: "Can't reach your server.") { Task { await search() } } }
                    else if onlineFailed { Text("Some online music couldn't be loaded.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 18) }
                    else if nothing { ContentUnavailableView.search(text: text) }
                }
            }.padding(.vertical, 12)
        }
        .navigationTitle("Search")
        .searchable(text: $text, prompt: "Films, shows, songs, artists")
        .autocorrectionDisabled()
        .task(id: text) { await search() }
        .task {
            guard ideas.isEmpty else { return }
            if jf.look.home == "kids" { ideas = Array(((try? await KidsHomeView.all()) ?? []).shuffled().prefix(18)) }
            else { ideas = (try? await jf.items(["IncludeItemTypes": "Movie,Series", "SortBy": "Random", "Limit": 18, "Filters": "IsUnplayed"])) ?? [] }
        }
    }

    private func of(_ type: String) -> [Item] { found.filter { $0.type == type } }

    private func search() async {
        let q = typed
        guard q.count > 1, !SpotifyList.accepts(q) else {
            found = []; episodes = []; onlineArtists = []; onlineAlbums = []; onlineSongs = []; state = ""; onlineFailed = false
            return
        }
        state = "searching"
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        async let library = try? jf.searchLibrary(q)
        async let parts = try? jf.items(["searchTerm": q, "Limit": 12, "IncludeItemTypes": "Episode", "EnableImageTypes": "Primary,Thumb"])
        async let artists = try? jf.searchOnline(q, for: .artists)
        async let albums = try? jf.searchOnline(q, for: .albums)
        async let songs = try? jf.searchOnline(q)
        // Each part shows as soon as it is there, unless something else has been typed by then.
        let a = await library
        guard !Task.isCancelled else { return }
        found = a ?? []
        let b = await parts
        guard !Task.isCancelled else { return }
        episodes = b ?? []
        let c = await artists
        guard !Task.isCancelled else { return }
        onlineArtists = c ?? []
        let d = await songs
        guard !Task.isCancelled else { return }
        onlineSongs = d ?? []
        let e = await albums
        guard !Task.isCancelled else { return }
        onlineAlbums = e ?? []
        onlineFailed = c == nil || d == nil || e == nil
        state = a == nil ? "failed" : "done"
    }
}
