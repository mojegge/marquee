import SwiftUI

// MARK: Colours

/// The same three looks as the website, each with its Christmas version. LookFont and LookArt hold their lettering and pictures.
struct Theme {
    var name = ""
    var background = Color(red: 0.043, green: 0.043, blue: 0.063)
    var panel = Color(red: 0.114, green: 0.114, blue: 0.157)
    var accent = Color(red: 1, green: 0.353, blue: 0.31)
    /// The colour of text.
    var ink = Color.primary
    var light = false
    /// Set while the Christmas look is on.
    var winter: Winter?

    init(_ name: String = "", winter: Bool = false) {
        self.name = ["kuromi", "baby"].contains(name) ? name : ""
        self.winter = winter ? Winter(name) : nil
        if name == "kuromi" {
            background = Color(red: 0.047, green: 0.031, blue: 0.071)
            panel = Color(red: 0.137, green: 0.094, blue: 0.196)
            accent = Color(red: 1, green: 0.478, blue: 0.722)
            if winter { background = Color(hex: 0x0b0a1c); panel = Color(hex: 0x211d42) }
        } else if name == "baby" {
            background = Color(red: 1, green: 0.953, blue: 0.973)
            panel = Color(red: 1, green: 0.851, blue: 0.91)
            accent = Color(red: 0.839, green: 0.251, blue: 0.498)
            ink = Color(hex: 0x64304a)
            light = true
        } else if winter {
            background = Color(hex: 0x08111f)
            panel = Color(hex: 0x182943)
            accent = Color(hex: 0xff6464)
        }
    }
}
extension EnvironmentValues { @Entry var theme = Theme() }

// MARK: Glass, with a plain stand-in before iOS 26

extension View {
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent).foregroundStyle(.white) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent).foregroundStyle(.white) } else { buttonStyle(.bordered) }
        }
    }
    @ViewBuilder func glass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) { glassEffect(.regular, in: shape) } else { background(.regularMaterial, in: shape) }
    }
}

// MARK: Pictures

enum Pictures {
    private static let memory: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.totalCostLimit = 120 << 20
        return c
    }()
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 400 << 20)
        c.requestCachePolicy = .returnCacheDataElseLoad // picture addresses change when the picture does
        return URLSession(configuration: c)
    }()

    static func ready(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    static func load(_ url: URL) async -> UIImage? {
        if let image = ready(url) { return image }
        guard let (data, _) = try? await session.data(from: url), let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        memory.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        return image
    }
}

/// Fills the space it is given.
struct Artwork: View {
    let item: Item
    let kind: Jellyfin.Picture
    var width = 400
    @State private var image: UIImage?
    @State private var shown: URL?
    @Environment(\.theme) private var theme

    var body: some View {
        let url = Jellyfin.shared.picture(item, kind, width: width)
        let now = shown == url ? image : url.flatMap(Pictures.ready)
        theme.panel
            .overlay {
                if let now { Image(uiImage: now).resizable().scaledToFill().transition(.opacity) }
                else if url == nil {
                    Image(systemName: item.type == "MusicArtist" ? "music.microphone" : item.isMusic ? "music.note" : "film").font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: url) {
                guard let url else { return }
                let loaded = await Pictures.load(url)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { image = loaded; shown = url } }
            }
    }
}

// MARK: Cards and rows

enum CardShape { case poster, wide, square }

struct Card: View {
    let item: Item
    var shape: CardShape = .poster
    /// Nil fills the column it is in.
    var width: CGFloat?
    /// The page this card opens grows out of its picture.
    var source: UUID?
    @Environment(\.theme) private var theme

    private var title: String { shape == .wide && item.type == "Episode" ? item.seriesName ?? item.title : item.title }
    private var detail: String {
        switch item.type {
        case "Episode": return "\(item.episodeCode) · \(item.title)"
        case "MusicAlbum": return item.albumArtist ?? item.productionYear.map(String.init) ?? ""
        case "Audio": return item.artistLine
        case "Playlist": return item.childCount.map { "\($0) songs" } ?? ""
        default: return item.productionYear.map(String.init) ?? ""
        }
    }

    var body: some View {
        let round = item.type == "MusicArtist"
        VStack(alignment: round ? .center : .leading, spacing: 5) {
            Artwork(item: item, kind: shape == .wide ? .wide : .poster, width: shape == .wide ? 560 : 400)
                .aspectRatio(shape == .poster ? 2 / 3 : shape == .wide ? 16 / 9 : 1, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let done = item.userData?.playedPercentage, done > 0, item.userData?.played != true, !item.isMusic {
                        ProgressView(value: min(done, 100), total: 100).padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    let left = item.type == "Series" ? item.userData?.unplayedItemCount ?? 0 : 0, seen = item.userData?.played == true && !item.isMusic
                    if left > 0 || seen {
                        Group { if left > 0 { Text("\(left)") } else { Image(systemName: "checkmark") } }
                            .font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 4).background(.black.opacity(0.6), in: .capsule).padding(6)
                    }
                }
                .modifier(CardEdge(round: round, seed: item.id.hashValue))
                .modifier(ZoomSource(id: source))
            HStack(spacing: 4) {
                if item.isExplicit { Image(systemName: "e.square.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Explicit") }
                Text(title).font(.footnote.weight(.semibold))
            }.lineLimit(1)
            Text(detail.isEmpty ? " " : detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: width)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct CardEdge: ViewModifier {
    let round: Bool, seed: Int
    func body(content: Content) -> some View { if round { content.clipShape(.circle) } else { content.lookFrame(corner: 12, seed: seed) } }
}

/// What a tap does: songs play, half-watched things carry on, everything else opens its page.
struct CardLink: View {
    let item: Item
    var shape: CardShape = .poster
    var width: CGFloat?
    var plays = false
    var among: [Item] = []
    @State private var source = UUID()

    var body: some View {
        Group {
            if item.type == "Audio" {
                Button { MusicPlayer.shared.play(among.isEmpty ? [item] : among, at: among.firstIndex(of: item) ?? 0) } label: { card }
            } else if plays {
                Button { VideoPlayer.shared.play(item) } label: { card }
            } else {
                NavigationLink(value: Opened(item: item, source: source)) { card }
            }
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            if item.type == "Audio" { SongMenu(song: item) }
            else if item.type == "MusicAlbum" { GoToButtons(item: item) }
            if plays { NavigationLink(value: item) { Label(item.type == "Episode" ? "Go to show" : "Details", systemImage: "info.circle") } }
        }
    }
    private var card: some View { Card(item: item, shape: shape, width: width, source: source) }
}

struct Row: View {
    let title: String
    let items: [Item]
    var shape: CardShape = .poster
    var plays = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                RowTitle(title: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { it in
                            CardLink(item: it, shape: shape, width: shape == .wide ? 230 : shape == .square ? 140 : 122, plays: plays, among: items)
                                .scrollTransition(axis: .horizontal) { [still] card, phase in
                                    card.scaleEffect(still || phase.isIdentity ? 1 : 0.86).opacity(still || phase.isIdentity ? 1 : 0.6)
                                }
                        }
                    }
                    .padding(.horizontal, 18)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

/// Opens an artist or an album from anywhere, also from the player: the tab in front shows the page.
@MainActor @Observable final class Wayfinder {
    static let shared = Wayfinder()
    var wanted: Item?
    /// Set once nothing is in front of the tabs any more.
    var next: Item?

    func open(_ item: Item) {
        guard item.online == nil else { wanted = item; return }
        Task { wanted = (try? await Jellyfin.shared.item(item.id)) ?? item } // with its picture and heart
    }
}

struct GoToButtons: View {
    let item: Item
    var body: some View {
        if !Jellyfin.shared.unreachable {
            let artists = item.artistPages
            ForEach(artists) { artist in
                Button { Wayfinder.shared.open(artist) } label: { Label(artists.count > 1 ? "Go to \(artist.title)" : "Go to artist", systemImage: "music.microphone") }
            }
            if let album = item.albumPage {
                Button { Wayfinder.shared.open(album) } label: { Label(item.isSingle ? "Go to single" : "Go to album", systemImage: "square.stack") }
            }
        }
    }
}

/// A name that opens the artist's page, or a choice when there are several.
struct ArtistLink: View {
    let item: Item?
    let name: String
    var body: some View {
        let artists = Jellyfin.shared.unreachable ? [] : item?.artistPages ?? []
        if artists.count > 1 {
            Menu { ForEach(artists) { artist in Button(artist.title) { Wayfinder.shared.open(artist) } } } label: { Text(name) }.buttonStyle(.plain).accessibilityHint("Shows the artists")
        } else if let artist = artists.first {
            Button { Wayfinder.shared.open(artist) } label: { Text(name) }.buttonStyle(.plain).accessibilityHint("Opens the artist")
        } else { Text(name) }
    }
}

struct SongMenu: View {
    let song: Item
    @State private var saved = Downloads.shared
    var body: some View {
        GoToButtons(item: song)
        Divider()
        Button { MusicPlayer.shared.playNext(song) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { MusicPlayer.shared.addToQueue(song) } label: { Label("Add to queue", systemImage: "text.append") }
        if saved.has(song) {
            Button(role: .destructive) { saved.remove(song) } label: { Label("Remove download", systemImage: "trash") }
        } else if !saved.isWaiting(song) {
            Button { saved.save([song]) } label: { Label("Download to this phone", systemImage: "arrow.down.circle") }
        }
        if let online = song.online {
            Button {
                Task {
                    do { try await Jellyfin.shared.addToLibrary(online); MusicPlayer.shared.problem = "Adding “\(song.title)” to your library." }
                    catch { MusicPlayer.shared.problem = error.localizedDescription }
                }
            } label: { Label("Add to my library", systemImage: "plus.circle") }
        }
    }
}

struct SongRow: View {
    let song: Item
    var number: Int?
    let play: () -> Void
    @State private var music = MusicPlayer.shared
    @State private var saved = Downloads.shared

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    let playing = music.song == song
                    if number != nil, playing { PlayingMark(moving: music.playing).frame(width: 26) }
                    else if let number { Text("\(number)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 26) }
                    else { Artwork(item: song, kind: .poster, width: 120).frame(width: 44, height: 44).overlay { if playing { Color.black.opacity(0.5); PlayingMark(moving: music.playing).foregroundStyle(.white) } }.clipShape(.rect(cornerRadius: 7)) }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if song.isExplicit { Image(systemName: "e.square.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Explicit") }
                            Text(song.title).foregroundStyle(playing ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        }
                        Text(song.artistLine).font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                    if saved.has(song) { Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Downloaded") }
                    else if saved.isWaiting(song) { Image(systemName: "arrow.down.circle.dotted").font(.caption).foregroundStyle(.tint).accessibilityLabel("Downloading") }
                    if song.seconds > 0 { Text(clock(song.seconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }.contentShape(.rect)
            }.buttonStyle(.plain)
            Menu { SongMenu(song: song) } label: { Image(systemName: "ellipsis").frame(width: 32, height: 36).contentShape(.rect) }
                .foregroundStyle(.secondary).accessibilityLabel("More for \(song.title)")
        }
        .padding(.horizontal, 18).padding(.vertical, 5)
    }
}

/// Moves while the song in this row plays.
struct PlayingMark: View {
    let moving: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Image(systemName: "waveform").foregroundStyle(.tint).symbolEffect(.variableColor.iterative, isActive: moving && !still).accessibilityLabel("Playing")
    }
}

/// The first few songs, with a button for the rest.
struct SongSection: View {
    var title: String?
    let songs: [Item]
    var first = 8
    @State private var all = false

    var body: some View {
        if !songs.isEmpty {
            LazyVStack(alignment: .leading, spacing: 4) {
                if let title { RowTitle(title: title) }
                ForEach(all ? songs : Array(songs.prefix(first))) { song in SongRow(song: song) { MusicPlayer.shared.play(songs, at: songs.firstIndex(of: song) ?? 0) } }
                if !all, songs.count > first {
                    Button("Show all \(songs.count) songs") { withAnimation(.smooth) { all = true } }.glassButton().padding(.horizontal, 18).padding(.top, 6)
                }
            }
        }
    }
}

func clock(_ seconds: Double) -> String {
    let s = Int(max(0, seconds.isFinite ? seconds : 0))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

struct LoadProblem: View {
    let text: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView { Label("Couldn't load this", systemImage: "exclamationmark.triangle") } description: { Text(text) } actions: {
            Button("Try again", action: retry).glassButton(prominent: true)
        }.padding(.top, 60)
    }
}

struct AccountButton: ViewModifier {
    @State private var open = false
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { open = true } label: { Image(systemName: "person.crop.circle") }.accessibilityLabel("Settings")
            }
        }.sheet(isPresented: $open) { AccountView() }
    }
}
