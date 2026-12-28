import AVKit
import SwiftUI

struct MusicView: View {
    enum Part: String, CaseIterable { case start = "For you", albums = "Albums", artists = "Artists", songs = "Songs", playlists = "Playlists", downloaded = "Downloaded" }
    @State private var part = Part(rawValue: UserDefaults.standard.string(forKey: "part") ?? "") ?? .start
    @State private var shelves: [Shelf] = []
    @State private var items: [Item] = []
    @State private var done = false
    @State private var busy = false
    @State private var problem: String?
    private let jf = Jellyfin.shared
    private var library: String? { jf.views.first { $0.collectionType == "music" }?.id }

    var body: some View {
        ScrollView {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Part.allCases, id: \.self) { p in
                        Button(p.rawValue) { part = p }.glassButton(prominent: p == part).accessibilityAddTraits(p == part ? .isSelected : [])
                    }
                }.padding(.horizontal, 18).padding(.vertical, 6)
            }
            if part == .playlists { SpotifyShelf() }
            switch part {
            case .start: LazyVStack(alignment: .leading, spacing: 26) { ForEach(shelves) { Row(title: $0.title, items: $0.items, shape: $0.shape) } }.padding(.top, 8)
            case .downloaded: DownloadsView()
            case .songs:
                LazyVStack(spacing: 0) {
                    ForEach(items) { s in SongRow(song: s) { MusicPlayer.shared.play(items, at: items.firstIndex(of: s) ?? 0) }.onAppear { more(s) } }
                }
            default:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 14, alignment: .top)], spacing: 18) {
                    ForEach(items) { it in CardLink(item: it, shape: .square).onAppear { more(it) } }
                }.padding(.horizontal, 18).padding(.top, 8)
            }
            if busy { ProgressView().padding(30) }
            else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else if done, part != .playlists, part != .downloaded, part == .start ? shelves.allSatisfy(\.items.isEmpty) : items.isEmpty { ContentUnavailableView("Nothing here yet", systemImage: "music.note").padding(.top, 40) }
        }
        .navigationTitle("Music")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SpotifyImportView() } label: { Label("Import from Spotify", systemImage: "square.and.arrow.down") }
            }
            ToolbarItem(placement: .topBarTrailing) { Button { shuffleAll() } label: { Image(systemName: "shuffle") }.accessibilityLabel("Shuffle everything") } }
        .task(id: part) { if loadedFor != part || problem != nil { await reload() } }
        .refreshable { await reload() }
    }

    private func more(_ it: Item) { if it == items.last { Task { await load() } } }
    @State private var loadedFor: Part?
    private func reload() async { loadedFor = part; items = []; done = false; busy = false; await load() }

    private func shuffleAll() {
        Task {
            do { MusicPlayer.shared.play(try await jf.items(["ParentId": library, "IncludeItemTypes": "Audio", "SortBy": "Random", "Limit": 200])) }
            catch { MusicPlayer.shared.problem = error.localizedDescription }
        }
    }

    private func load() async {
        guard !busy, !done else { return }
        busy = true
        let wanted = part
        do {
            var page: [Item] = []
            let common: [String: Any?] = ["ParentId": library, "StartIndex": items.count, "Limit": 80, "SortBy": "SortName"]
            switch wanted {
            case .start:
                let songs: [String: Any?] = ["ParentId": library, "IncludeItemTypes": "Audio", "Filters": "IsPlayed", "SortOrder": "Descending", "Limit": 30]
                let recent = try await jf.items(songs.merging(["SortBy": "DatePlayed"]) { $1 })
                let most = try await jf.items(songs.merging(["SortBy": "PlayCount"]) { $1 })
                let new = try await jf.list("/Items/Latest", ["ParentId": library, "IncludeItemTypes": "Audio", "GroupItems": true, "Limit": 20])
                let loved = try await jf.items(["ParentId": library, "IncludeItemTypes": "MusicAlbum", "Filters": "IsFavorite", "SortBy": "SortName", "Limit": 30])
                if wanted == part {
                    shelves = [Shelf(title: "Recently played", items: recent, shape: .square), Shelf(title: "On repeat", items: most, shape: .square),
                               Shelf(title: "New in your library", items: new, shape: .square), Shelf(title: "Favourite albums", items: loved, shape: .square)]
                }
            case .albums: page = try await jf.items(common.merging(["IncludeItemTypes": "MusicAlbum"]) { $1 })
            case .songs: page = try await jf.items(common.merging(["IncludeItemTypes": "Audio"]) { $1 })
            case .artists: page = try await jf.list("/Artists/AlbumArtists", common)
            case .downloaded: break
            case .playlists: page = try await jf.items(["IncludeItemTypes": "Playlist", "SortBy": "SortName", "Limit": 500, "Fields": "ChildCount"])
            }
            guard wanted == part else { return }
            items += page.filter { !items.contains($0) }
            // The explicit filter can shorten a page, so only an empty one means the end.
            done = page.isEmpty || wanted == .playlists
            problem = nil
        } catch { if wanted == part, !(error is CancellationError), (error as? URLError)?.code != .cancelled { problem = error.localizedDescription } }
        if wanted == part { busy = false }
    }
}

/// An album or a playlist.
struct SongListPage: View {
    let item: Item
    @State private var songs: [Item]?
    @State private var favourite: Bool?
    @State private var problem: String?
    private let jf = Jellyfin.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Artwork(item: item, kind: .poster, width: 800).frame(width: 230, height: 230).clipShape(.rect(cornerRadius: 18)).shadow(radius: 18, y: 8)
                Text(item.title).font(.title2.bold()).multilineTextAlignment(.center)
                if let artist = item.albumArtist { ArtistLink(item: item, name: artist).font(.headline).foregroundStyle(.tint) }
                Text([item.productionYear.map(String.init), songs.map { "\($0.count) songs" }].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button { MusicPlayer.shared.play(songs ?? []) } label: { Label("Play", systemImage: "play.fill").padding(.horizontal, 10).padding(.vertical, 4) }.glassButton(prominent: true)
                    Button { MusicPlayer.shared.play(songs ?? [], shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle").padding(.vertical, 4) }.glassButton()
                    let on = favourite ?? (item.userData?.isFavorite == true)
                    Button { Task { if (try? await jf.setFavourite(!on, item.id)) != nil { favourite = !on } } } label: { Image(systemName: on ? "heart.fill" : "heart").padding(.vertical, 4) }
                        .glassButton().accessibilityLabel(on ? "Remove from favourites" : "Add to favourites")
                    DownloadButton(item: item, songs: songs ?? [])
                }.fontWeight(.semibold).disabled(songs?.isEmpty != false)
            }.padding(.horizontal, 18).padding(.vertical, 12)
            if let songs {
                LazyVStack(spacing: 0) {
                    ForEach(Array(songs.enumerated()), id: \.offset) { n, song in
                        SongRow(song: song, number: item.type == "MusicAlbum" ? song.indexNumber ?? n + 1 : nil) { MusicPlayer.shared.play(songs, at: n) }
                    }
                }
            } else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else { ProgressView().padding(30) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { if songs == nil { await load() } }
    }

    private func load() async {
        do {
            songs = item.type == "Playlist" ? try await jf.list("/Playlists/\(item.id)/Items").filter { $0.type == "Audio" }
                : try await jf.items(["ParentId": item.id, "IncludeItemTypes": "Audio", "SortBy": "ParentIndexNumber,IndexNumber,SortName"])
        } catch { problem = error.localizedDescription }
    }
}

struct ArtistPage: View {
    let item: Item
    @State private var songs: [Item] = []
    @State private var albums: [Item] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Artwork(item: item, kind: .poster, width: 600).frame(width: 180, height: 180).clipShape(.circle)
                Text(item.title).font(.title.bold())
                HStack(spacing: 12) {
                    Button { MusicPlayer.shared.play(songs) } label: { Label("Play", systemImage: "play.fill").padding(.horizontal, 10).padding(.vertical, 4) }.glassButton(prominent: true)
                    Button { MusicPlayer.shared.play(songs, shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle").padding(.vertical, 4) }.glassButton()
                }.fontWeight(.semibold).disabled(songs.isEmpty)
            }.padding(.vertical, 12).frame(maxWidth: .infinity)
            if loading { ProgressView().padding(30) }
            LazyVStack(alignment: .leading, spacing: 22) {
                SongSection(songs: songs, first: 5)
                Row(title: "Albums", items: albums, shape: .square)
            }.padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let jf = Jellyfin.shared
            guard songs.isEmpty, albums.isEmpty else { return }
            songs = (try? await jf.items(["ArtistIds": item.id, "IncludeItemTypes": "Audio", "SortBy": "PlayCount,CommunityRating", "SortOrder": "Descending"])) ?? []
            albums = (try? await jf.items(["AlbumArtistIds": item.id, "IncludeItemTypes": "MusicAlbum", "SortBy": "ProductionYear,SortName", "SortOrder": "Descending"])) ?? []
            loading = false
        }
    }
}

/// An artist or an album that isn't in the library, with everything the music service has by them.
struct OnlineMusicPage: View {
    let item: Item
    @State private var page: OnlinePage?
    @State private var songs: [Item] = []
    @State private var problem: String?
    private let jf = Jellyfin.shared

    var body: some View {
        let artist = item.type == "MusicArtist"
        let by = page?.artist ?? item.albumArtist ?? ""
        ScrollView {
            VStack(spacing: 12) {
                Artwork(item: pictured, kind: .poster, width: 600).frame(width: 200, height: 200).clipShape(.rect(cornerRadius: artist ? 100 : 18))
                Text(item.title.isEmpty ? page?.title ?? "" : item.title).font(.title.bold()).multilineTextAlignment(.center)
                if !artist, !by.isEmpty { ArtistLink(item: songs.first, name: by).font(.headline).foregroundStyle(.tint) }
                Text([item.productionYear.map(String.init), page == nil ? nil : songs.count == 1 ? "1 song" : "\(songs.count) songs"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button { MusicPlayer.shared.play(songs) } label: { Label("Play", systemImage: "play.fill").padding(.horizontal, 10).padding(.vertical, 4) }.glassButton(prominent: true)
                    Button { MusicPlayer.shared.play(songs, shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle").padding(.vertical, 4) }.glassButton()
                }.fontWeight(.semibold).disabled(songs.isEmpty)
            }.padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: .infinity)
            if let page {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if page.partial == true { Text("Only part of this is available right now.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 18) }
                    SongSection(title: artist ? "Songs" : nil, songs: songs, first: artist ? 8 : .max)
                    Row(title: "Albums", items: jf.allowed((page.albums ?? []).map(\.item)), shape: .square)
                    Row(title: "Singles & EPs", items: jf.allowed((page.singles ?? []).map(\.item)), shape: .square)
                    if songs.isEmpty { ContentUnavailableView("No songs to play here", systemImage: "music.note") }
                }.padding(.bottom, 24)
            } else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else { ProgressView().padding(30) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
    }

    /// Opened from a song, an artist comes without a picture until the page is here.
    private var pictured: Item {
        var it = item
        if it.online?.thumb?.isEmpty != false { it.online?.thumb = page?.thumb }
        return it
    }

    private func load() async {
        problem = nil
        do {
            let loaded = try await jf.onlinePage(item)
            var seen = Set<String>()
            songs = jf.allowed((loaded.tracks ?? []).map(\.item)).filter { seen.insert($0.id).inserted } // a song can be listed twice
            withAnimation(.smooth) { page = loaded }
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

// MARK: The full player

struct NowPlayingView: View {
    enum Side { case cover, lyrics, queue }
    @State private var music = MusicPlayer.shared
    @State private var side = Side.cover
    @State private var dragging: Double?
    @State private var lyrics: [LyricLine]?
    @State private var favourite = false
    @State private var stage: Fun?
    @State private var backs = 0
    @State private var nexts = 0
    @State private var hearts = 0
    @Environment(\.accessibilityReduceMotion) private var still
    private var change: AnyTransition { still ? .opacity : AnyTransition(.blurReplace) }

    var body: some View {
        if let song = music.song {
            VStack(spacing: 18) {
                ZStack {
                    switch side {
                    case .cover:
                        Artwork(item: song, kind: .poster, width: 900).aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 22)).shadow(radius: 24, y: 12)
                            .scaleEffect(music.playing ? 1 : 0.84).animation(.spring(duration: 0.5, bounce: 0.4), value: music.playing)
                            .id(song.id).transition(change)
                    case .lyrics: lyricsView.transition(change)
                    case .queue: queueView.transition(change)
                    }
                }.frame(maxWidth: 520, maxHeight: .infinity)
                    .animation(.smooth(duration: 0.45), value: side).animation(.smooth(duration: 0.55), value: song.id)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.title2.bold())
                        ArtistLink(item: song, name: song.artistLine).font(.title3).foregroundStyle(.secondary)
                    }.lineLimit(1).id(song.id).transition(change)
                    Spacer()
                    if song.online == nil {
                        Button { Task { if (try? await Jellyfin.shared.setFavourite(!favourite, song.id)) != nil { favourite.toggle(); hearts += 1 } } } label: {
                            Image(systemName: favourite ? "heart.fill" : "heart").font(.title3).symbolEffect(.bounce, value: hearts).padding(6)
                        }.glassButton().accessibilityLabel(favourite ? "Remove from favourites" : "Add to favourites")
                    }
                    Menu { SongMenu(song: song) } label: { Image(systemName: "ellipsis").font(.title3).frame(width: 24, height: 24).padding(6) }.glassButton().accessibilityLabel("More for \(song.title)")
                }.animation(.smooth(duration: 0.45), value: song.id)
                VStack(spacing: 2) {
                    let length = max(music.length, 1)
                    Slider(value: .init(get: { min(dragging ?? music.time, length) }, set: { dragging = $0 }), in: 0...length) { editing in
                        if !editing, let to = dragging { music.seek(to: to); dragging = nil }
                    }.accessibilityLabel("Position")
                    HStack { Text(clock(dragging ?? music.time)); Spacer(); Text("-" + clock(length - (dragging ?? music.time))) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 44) {
                    Button { backs += 1; music.previous() } label: { Image(systemName: "backward.fill").font(.title).symbolEffect(.bounce, value: backs) }.accessibilityLabel("Previous song")
                    Button { music.toggle() } label: { PlayIcon(playing: music.playing).font(.system(size: 46)).frame(width: 60, height: 60) }.accessibilityLabel(music.playing ? "Pause" : "Play")
                    Button { nexts += 1; music.next() } label: { Image(systemName: "forward.fill").font(.title).symbolEffect(.bounce, value: nexts) }.accessibilityLabel("Next song")
                }.buttonStyle(PressStyle()).sensoryFeedback(.impact(weight: .light), trigger: music.playing)
                HStack {
                    tool("shuffle", "Shuffle", on: music.shuffled) { music.toggleShuffle() }
                    tool(music.repeats == .one ? "repeat.1" : "repeat", "Repeat", on: music.repeats != .off) { music.cycleRepeat() }
                    AirPlayButton().frame(width: 44, height: 44).frame(maxWidth: .infinity)
                    tool("quote.bubble", "Lyrics", on: side == .lyrics) { side = side == .lyrics ? .cover : .lyrics }
                    Menu {
                        ForEach([Fun.visuals, .sing, .sound]) { f in Button { stage = f } label: { Label(f.title, systemImage: f.icon) } }
                    } label: { Image(systemName: "sparkles").frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Visuals and sound")
                    tool("list.bullet", "Queue", on: side == .queue) { side = side == .queue ? .cover : .queue }
                }.glass(in: .capsule)
            }
            .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 14)
            .background {
                CoverGlow(song: song).ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)
            .presentationDragIndicator(.visible)
            .modifier(StageDoor(show: $stage))
            .task(id: song.id) {
                favourite = song.userData?.isFavorite == true
                lyrics = nil
                let found = await Jellyfin.shared.lyrics(song)
                if !Task.isCancelled { lyrics = found }
            }
        }
    }

    private func tool(_ icon: String, _ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var lyricsView: some View {
        if let lyrics, !lyrics.isEmpty {
            let current = lyrics.lastIndex { ($0.start ?? .infinity) <= music.time + 0.2 }
            let timed = lyrics.contains { $0.start != nil }
            ScrollViewReader { scroll in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(lyrics.enumerated()), id: \.offset) { n, line in
                            Text(line.text).font(timed ? .title2.bold() : .body).opacity(!timed || n == current ? 1 : 0.4)
                                .scaleEffect(!timed || still || n == current ? 1 : 0.92, anchor: .leading).animation(.spring(duration: 0.5, bounce: 0.3), value: current)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                                .onTapGesture { if let start = line.start { music.seek(to: start) } }.id(n)
                        }
                    }.padding(.vertical, 40)
                }
                .onChange(of: current, initial: true) { if let current { withAnimation(.smooth(duration: 0.6)) { scroll.scrollTo(current, anchor: .center) } } }
            }
        } else if lyrics == nil { ProgressView() } else { ContentUnavailableView("No lyrics for this song", systemImage: "quote.bubble") }
    }

    @State private var auto = AutoMix.shared
    private var mixStatus: String {
        guard auto.on else { return "Songs play one after another" }
        switch auto.state {
        case .making: return "Getting the next mix ready"
        case .ready: return "Next mix ready"
        case .plain: return "No mix for the next song"
        case .idle: return "Blends each song into the next"
        }
    }

    private var queueView: some View {
        VStack(spacing: 6) {
            Toggle(isOn: $auto.on) {
                Text("AutoMix").font(.headline)
                Text(mixStatus).font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 4)
            queueList
        }
    }

    private var queueList: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(music.queue.enumerated()), id: \.offset) { n, song in SongRow(song: song) { music.jump(to: n) }.opacity(n < music.index ? 0.5 : 1).id(n) }
                }
            }.onAppear { scroll.scrollTo(music.index, anchor: .top) }
        }.padding(.horizontal, -18)
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .label
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
