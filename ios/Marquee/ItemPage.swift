import SwiftUI

/// Opens the right page for whatever was tapped.
struct ItemPage: View {
    let item: Item
    var body: some View {
        switch item.type {
        case _ where item.online != nil: OnlineMusicPage(item: item)
        case "MusicAlbum", "Playlist": SongListPage(item: item)
        case "MusicArtist": ArtistPage(item: item)
        case "Movie", "Series", "Video": TitlePage(id: item.id, start: item)
        case "Episode", "Season": TitlePage(id: item.seriesId ?? item.id, start: item, season: item.type == "Season" ? item.id : item.seasonId)
        default: FolderPage(item: item)
        }
    }
}

/// A film or a show.
struct TitlePage: View {
    let id: String
    let start: Item
    var season: String?
    @State private var item: Item?
    @State private var similar: [Item] = []
    @State private var seasons: [Item] = []
    @State private var episodes: [Item] = []
    @State private var picked = ""
    @State private var choice = VideoPlayer.Choice()
    @State private var problem: String?
    @State private var video = VideoPlayer.shared
    @Environment(\.theme) private var theme
    private let jf = Jellyfin.shared

    var body: some View {
        ScrollView {
            if let it = item ?? (start.id == id && problem == nil ? start : nil) { // what the card knew, until the rest is here
                VStack(alignment: .leading, spacing: 18) {
                    Artwork(item: it, kind: it.backdropImageTags?.isEmpty == false ? .backdrop : .poster, width: 1280)
                        .containerRelativeFrame(.vertical) { height, _ in max(300, height * 0.45) }
                        .overlay { Fade() }
                        .modifier(Stretch())
                    details(it).padding(.horizontal, 18)
                    if it.type == "Series" { episodeList }
                    Row(title: "More like this", items: similar)
                }.padding(.bottom, 24)
            } else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else { Loading().padding(.top, 240) }
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .task { if item == nil || similar.isEmpty { await load() } }
        .task(id: picked) { await loadEpisodes() }
        .onChange(of: video.closed) { Task { item = (try? await jf.item(id)) ?? item; await loadEpisodes() } }
    }

    @ViewBuilder private func details(_ it: Item) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(it.title).font(.largeTitle.weight(.heavy))
            Text(facts(it)).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                let resumes = it.type != "Series" && it.resumeSeconds > 0
                Button { video.play(it, choice: choice) } label: {
                    Label(resumes ? "Resume" : "Play", systemImage: "play.fill").lineLimit(1).fontWeight(.semibold).padding(.horizontal, 8).padding(.vertical, 5)
                }.glassButton(prominent: true)
                if resumes {
                    Button { video.play(it, from: 0, choice: choice) } label: { Image(systemName: "arrow.counterclockwise").padding(.vertical, 5) }.glassButton().accessibilityLabel("Play from the start")
                }
                let mine = it.userData?.isFavorite == true, seen = it.userData?.played == true
                Button { change(it, favourite: !mine) } label: { Image(systemName: mine ? "heart.fill" : "heart").padding(.vertical, 5) }
                    .glassButton().accessibilityLabel(mine ? "Remove from my list" : "Add to my list")
                Button { change(it, watched: !seen) } label: { Image(systemName: seen ? "checkmark.circle.fill" : "checkmark.circle").padding(.vertical, 5) }
                    .glassButton().accessibilityLabel(seen ? "Mark unwatched" : "Mark watched")
            }
            TogetherButton(item: it, choice: choice)
            if it.type != "Series", it.resumeSeconds > 0 { Text("Stopped at \(clock(it.resumeSeconds)) of \(clock(it.seconds))").font(.footnote).foregroundStyle(.secondary) }
            if let source = it.mediaSources?.first { tracks(source, it) }
            CollectionChips(item: it)
            if let line = it.taglines?.first, !line.isEmpty { Text(line).italic().foregroundStyle(.secondary) }
            if let overview = it.overview { Text(overview) }
            let cast = (it.people ?? []).prefix(6).compactMap(\.name)
            if !cast.isEmpty { Text("With " + cast.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func facts(_ it: Item) -> String {
        [it.productionYear.map(String.init), it.officialRating, it.type != "Series" && it.seconds > 0 ? "\(Int(it.seconds / 60)) min" : nil,
         it.communityRating.map { String(format: "★ %.1f", $0) }, it.genres?.prefix(3).joined(separator: ", ")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Sound and subtitles are picked before the film starts.
    @ViewBuilder private func tracks(_ source: MediaSource, _ it: Item) -> some View {
        let audio = choice.audio ?? VideoPlayer.pickAudio(source, original: it.originalLanguage)
        let subtitle = choice.subtitle ?? VideoPlayer.pickSubtitle(source, audio: audio)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { trackMenus(source, audio, subtitle) }
            VStack(alignment: .leading, spacing: 8) { trackMenus(source, audio, subtitle) }
        }.font(.footnote)
    }

    @ViewBuilder private func trackMenus(_ source: MediaSource, _ audio: Int?, _ subtitle: Int) -> some View {
        if source.audio.count > 1 {
            Menu {
                Picker("Sound", selection: .init(get: { audio ?? -1 }, set: { choice.audio = $0 })) { ForEach(source.audio, id: \.index) { Text($0.label).tag($0.index) } }
            } label: { Label(source.audio.first { $0.index == audio }?.label ?? "Sound", systemImage: "speaker.wave.2").lineLimit(1) }.glassButton()
        }
        if !source.subtitles.isEmpty {
            Menu {
                Picker("Subtitles", selection: .init(get: { subtitle }, set: { choice.subtitle = $0 })) {
                    Text("Off").tag(-1)
                    ForEach(source.subtitles, id: \.index) { Text($0.label).tag($0.index) }
                }
            } label: { Label(source.subtitles.first { $0.index == subtitle }?.label ?? "Subtitles off", systemImage: "captions.bubble").lineLimit(1) }.glassButton()
        }
    }

    private var episodeList: some View {
        VStack(alignment: .leading, spacing: 14) {
            if seasons.count > 1 {
                Menu { Picker("Season", selection: $picked) { ForEach(seasons) { Text($0.title).tag($0.id) } } } label: {
                    HStack { Text(seasons.first { $0.id == picked }?.title ?? "Season"); Image(systemName: "chevron.down").font(.footnote.bold()) }.font(.headline)
                }.glassButton()
            } else if let only = seasons.first { Text(only.title).font(.title3.bold()) }
            ForEach(episodes) { ep in
                Button { video.play(ep) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Artwork(item: ep, kind: .wide, width: 400).frame(width: 140, height: 79)
                            .overlay(alignment: .bottom) {
                                if let p = ep.userData?.playedPercentage, p > 0, ep.userData?.played != true { ProgressView(value: min(p, 100), total: 100).padding(6) }
                            }
                            .clipShape(.rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Text("\(ep.indexNumber.map { "\($0). " } ?? "")\(ep.title)").font(.subheadline.weight(.semibold)).lineLimit(2)
                                if ep.userData?.played == true { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.tint).accessibilityLabel("Watched") }
                            }
                            if ep.seconds > 0 { Text("\(Int(ep.seconds / 60)) min").font(.caption).foregroundStyle(.secondary) }
                            Text(ep.overview ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    let seen = ep.userData?.played == true
                    Button { Task { try? await jf.setWatched(!seen, ep.id); await loadEpisodes() } } label: { Label(seen ? "Mark unwatched" : "Mark watched", systemImage: "checkmark.circle") }
                }
            }
        }.padding(.horizontal, 18)
    }

    private func load() async {
        do {
            let it = try await jf.item(id)
            withAnimation(.smooth) { item = it }
            problem = nil
            if it.type == "Series" {
                seasons = try await jf.list("/Shows/\(id)/Seasons", [:])
                if picked.isEmpty { picked = season ?? seasons.first { ($0.userData?.unplayedItemCount ?? 0) > 0 }?.id ?? seasons.first?.id ?? "" }
            }
            similar = (try? await jf.list("/Items/\(id)/Similar", ["Limit": 16])) ?? []
        } catch { if item == nil { problem = error.localizedDescription } }
    }

    private func loadEpisodes() async {
        guard !picked.isEmpty else { return }
        let season = picked
        let found = try? await jf.list("/Shows/\(id)/Episodes", ["SeasonId": season, "Fields": "Overview"])
        if season == picked, let found { episodes = found }
    }

    private func change(_ it: Item, favourite: Bool? = nil, watched: Bool? = nil) {
        Task {
            do {
                if let favourite { try await jf.setFavourite(favourite, it.id) }
                if let watched { try await jf.setWatched(watched, it.id) }
                item = try await jf.item(it.id)
                if watched != nil { await loadEpisodes() }
            } catch { video.problem = error.localizedDescription }
        }
    }
}

/// Collections, libraries and anything else that holds things.
struct FolderPage: View {
    let item: Item
    @State private var items: [Item]?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            if let items {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)], spacing: 16) {
                    ForEach(items) { CardLink(item: $0, shape: $0.isMusic ? .square : .poster) }
                }.padding(.horizontal, 18)
                if items.isEmpty { ContentUnavailableView("Nothing here", systemImage: "folder") }
            } else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else { Loading().padding(.top, 200) }
        }
        .navigationTitle(item.title)
        .task { if items == nil { await load() } }
    }

    private func load() async {
        let types = ["movies": "Movie", "tvshows": "Series", "music": "MusicAlbum", "playlists": "Playlist", "boxsets": "BoxSet"][item.collectionType ?? ""]
        do {
            items = try await Jellyfin.shared.items(["ParentId": item.id, "Recursive": types != nil, "IncludeItemTypes": types, "SortBy": item.type == "BoxSet" ? "ProductionYear,SortName" : "SortName", "Limit": 500])
        } catch { problem = error.localizedDescription }
    }
}
