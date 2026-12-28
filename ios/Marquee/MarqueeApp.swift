import SwiftUI

@main
struct MarqueeApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
            .backgroundTask(.urlSession(Downloads.session)) { await Downloads.shared.wake() }
    }
}

enum Place: String, Hashable { case home, movies, shows, music, search }

struct RootView: View {
    @State private var jf = Jellyfin.shared
    @State private var video = VideoPlayer.shared
    @State private var saved = Downloads.shared
    @State private var music = MusicPlayer.shared
    @AppStorage("winter") private var winter = "auto"
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let theme = self.theme
        screen(theme)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LookBackdrop())
        .overlay { if video.opening { opening } }
        .font(.body)
        .environment(\.theme, theme)
        .tint(theme.accent)
        .preferredColorScheme(theme.light ? .light : .dark)
        .task(id: jf.me) { if !jf.ready { await jf.start() } } // also runs when a film closes, which must not start over
        .task(id: artFor) { await LookArt.shared.load() }
        .task(id: roomsFor) { if phase != .background { await Together.shared.watchRooms() } }
        .onChange(of: phase) { if phase == ScenePhase.active { cameBack() } }
        .alert("Sorry", isPresented: videoProblem) {} message: { Text(video.problem ?? "") }
        .alert("Music", isPresented: musicProblem) {} message: { Text(music.problem ?? "") }
        #if DEBUG
        .task { Task { await Rehearsal.run() } }
        #endif
    }

    /// The sign-in page is plain Marquee: looks belong to a person.
    private var theme: Theme {
        let theme = jf.me == nil ? Theme() : Theme(jf.look.theme, winter: Winter.on(winter))
        LookFont.use(theme.name)
        return theme
    }
    // Kept apart from the body, which is otherwise too much for the compiler in one go.
    private var videoProblem: Binding<Bool> { .init(get: { video.problem != nil }, set: { if !$0 { video.problem = nil } }) }
    private var musicProblem: Binding<Bool> { .init(get: { music.problem != nil }, set: { if !$0 { music.problem = nil } }) }
    private func cameBack() { Task { if jf.unreachable { await jf.start() } else { await saved.carryOn() } } }
    private var opening: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Opening…").font(.headline)
            Button("Cancel") { video.cancelOpening() }.glassButton()
        }.padding(28).glass(in: .rect(cornerRadius: 24))
    }
    private var roomsFor: [String] { [jf.me?.userId ?? "", phase == .background ? "away" : "here"] }
    private var artFor: [String] { [jf.look.theme, jf.me?.userId ?? "", jf.ready ? "ready" : ""] + (jf.look.pals ?? []) }

    @ViewBuilder private func screen(_ theme: Theme) -> some View {
        if jf.me == nil {
            SignInView()
        } else if jf.unreachable, !saved.isEmpty {
            OfflineView { await jf.start() }
        } else if jf.unreachable {
            ContentUnavailableView {
                Label("Can't reach your server", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check your internet connection, then try again.")
            } actions: {
                Button("Try again") { Task { await jf.start() } }.glassButton(prominent: true)
                Button("Sign out") { jf.signOut() }.glassButton()
            }
        } else if jf.ready {
            MainTabs().id("\(jf.me?.userId ?? "") \(theme.name)")
                .overlay { if let winter = theme.winter { Snowfall(colour: UIColor(winter.flake)).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) } }
        } else {
            Loading()
        }
    }
}

struct MainTabs: View {
    @State private var place = Place(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .home
    @State private var music = MusicPlayer.shared
    @State private var playerOpen = false
    @State private var way = Wayfinder.shared
    @Namespace private var space
    #if DEBUG
    @State private var rehearsed: Fun?
    #endif
    private let jf = Jellyfin.shared

    var body: some View {
        TabView(selection: $place) {
            Tab("Home", systemImage: "house.fill", value: Place.home) {
                page(.home) { if jf.look.home == "kids" { KidsHomeView() } else { HomeView(go: { place = $0 }) } }
            }
            Tab("Movies", systemImage: "film.fill", value: Place.movies) { page(.movies) { LibraryView(kind: .movies) } }
            Tab("Shows", systemImage: "tv.fill", value: Place.shows) { page(.shows) { LibraryView(kind: .shows) } }
            Tab("Music", systemImage: "music.note", value: Place.music) { page(.music) { MusicView() } }
            Tab(value: Place.search, role: .search) { page(.search) { SearchView() } }
        }
        .modifier(MiniPlayerBar(open: $playerOpen, space: space))
        .overlay(alignment: .bottom) { InviteBanner() }
        .sheet(isPresented: $playerOpen, onDismiss: goOn) { NowPlayingView().navigationTransition(.zoom(sourceID: "player", in: space)) }
        .onChange(of: way.wanted) { if playerOpen { playerOpen = false } else { goOn() } }
        #if DEBUG
        .modifier(StageDoor(show: $rehearsed))
        .task { if let f = UserDefaults.standard.string(forKey: "stage").flatMap({ Fun(rawValue: $0) }) { try? await Task.sleep(for: .seconds(8)); rehearsed = f } }
        #endif
        .onChange(of: music.song == nil) { if music.song == nil { playerOpen = false } }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "player") { try? await Task.sleep(for: .seconds(12)); playerOpen = true } }
        .task { if UserDefaults.standard.bool(forKey: "goto") { try? await Task.sleep(for: .seconds(18)); if let artist = music.song?.artistPages.first { way.open(artist) } } }
        #endif
    }

    /// The page waits for the player to close, which needs the small player on screen to shrink into.
    private func goOn() { if let item = way.wanted { way.next = item; way.wanted = nil } }

    @ViewBuilder private func page<V: View>(_ tab: Place, @ViewBuilder _ content: () -> V) -> some View {
        let stack = Pages(root: content(), front: place == tab)
        if #available(iOS 26.0, *) { stack } else {
            stack.safeAreaInset(edge: .bottom) {
                if music.song != nil {
                    MiniPlayer(open: $playerOpen, space: space).frame(height: 56).background(.regularMaterial, in: .rect(cornerRadius: 16)).padding(.horizontal, 10).padding(.bottom, 6)
                }
            }
        }
    }
}

/// A stack of pages, where tapping anything opens it.
struct Pages<Root: View>: View {
    let root: Root
    /// Whether this is the tab on screen, which is where "Go to artist" and the like open.
    let front: Bool
    @State private var path = NavigationPath()
    @State private var way = Wayfinder.shared
    @Namespace private var space
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack(path: $path) {
            dressed(root)
                .navigationDestination(for: Item.self) { dressed(ItemPage(item: $0)) }
                .navigationDestination(for: Opened.self) { dressed(ItemPage(item: $0.item)).navigationTransition(.zoom(sourceID: $0.source, in: space)) }
                .navigationDestination(for: Extra.self) { dressed(ExtraPage(extra: $0)) }
        }
        .environment(\.zoom, space)
        .onChange(of: way.next) { if front, let item = way.next { path.append(item); way.next = nil } }
        #if DEBUG
        .task { if let id = UserDefaults.standard.string(forKey: "open"), path.isEmpty, let it = try? await Jellyfin.shared.item(id) { path.append(it) } }
        .task { if let id = UserDefaults.standard.string(forKey: "artist"), path.isEmpty { path.append(OnlineCard(id: id, title: "Web Band", kind: "artist").item) } }
        .task { if let name = UserDefaults.standard.string(forKey: "go"), path.isEmpty, let extra = Extra(name) { path.append(extra) } }
        #endif
    }

    private func dressed<V: View>(_ page: V) -> some View {
        page.background(LookBackdrop()).foregroundStyle(theme.light ? AnyShapeStyle(theme.ink) : AnyShapeStyle(.primary))
    }
}

/// Pages that aren't about one title.
enum Extra: Hashable {
    case collections, collection(String), playground, fun(Fun), match(String), together

    init?(_ name: String) {
        if name == "collections" { self = .collections }
        else if name == "playground" { self = .playground }
        else if name == "together" { self = .together }
        else if let fun = Fun(rawValue: name) { self = .fun(fun) }
        else if name == "ABCDE" { self = .match(name) } // the simulator checks' game
        else if FilmCollection.all.contains(where: { $0.id == name }) { self = .collection(name) } else { return nil }
    }
}

struct ExtraPage: View {
    let extra: Extra
    var body: some View {
        switch extra {
        case .collections: CollectionsPage()
        case .collection(let id): if let set = FilmCollection.all.first(where: { $0.id == id }) { CollectionPage(set: set) }
        case .playground: PlaygroundPage()
        case .fun(let fun): FunPage(fun: fun)
        case .match(let code): MatchGame(code: code)
        case .together: TogetherPage()
        }
    }
}

/// Apple's glass bar above the tabs, which shrinks next to them as you scroll.
struct MiniPlayerBar: ViewModifier {
    @Binding var open: Bool
    let space: Namespace.ID
    @State private var music = MusicPlayer.shared

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory(isEnabled: music.song != nil) { MiniPlayer(open: $open, space: space) }
        } else if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown).tabViewBottomAccessory { MiniPlayer(open: $open, space: space) }
        } else {
            content
        }
    }
}

struct MiniPlayer: View {
    @Binding var open: Bool
    let space: Namespace.ID
    @State private var music = MusicPlayer.shared

    var body: some View {
        HStack(spacing: 10) {
            if let song = music.song {
                Button { open = true } label: {
                    HStack(spacing: 10) {
                        Artwork(item: song, kind: .poster, width: 120).frame(width: 34, height: 34).clipShape(.rect(cornerRadius: 7))
                            .matchedTransitionSource(id: "player", in: space)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(song.title).font(.subheadline.weight(.semibold))
                            Text(song.artistLine).font(.caption).foregroundStyle(.secondary)
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }.contentShape(.rect)
                }
                .accessibilityHint("Opens the player")
                Button { music.toggle() } label: { PlayIcon(playing: music.playing).font(.title3).frame(width: 40, height: 40) }
                    .accessibilityLabel(music.playing ? "Pause" : "Play")
                Button { music.next() } label: { Image(systemName: "forward.fill").font(.body).frame(width: 36, height: 40) }
                    .accessibilityLabel("Next song")
            } else {
                Text("Nothing playing").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
    }
}

struct SignInView: View {
    var adding = false
    @State private var home = ""
    @State private var away = ""
    @State private var user = ""
    @State private var password = ""
    @State private var problem = ""
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss
    private let jf = Jellyfin.shared

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Text("Marquee").font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(.tint)
                    Text("Your films, shows and music, from your own server.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
            Section("Server") {
                TextField("Server address", text: $home).textContentType(.URL)
                TextField("Away address (optional)", text: $away).textContentType(.URL)
            }.keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Section {
                TextField("Username", text: $user).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password).textContentType(.password).onSubmit(signIn)
            } header: { Text("You") } footer: { Text(problem).foregroundStyle(.red) }
            Section {
                Button(action: signIn) {
                    Group { if busy { ProgressView() } else { Text("Sign in").fontWeight(.semibold) } }.frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .glassButton(prominent: true)
                .disabled(busy || home.isEmpty && away.isEmpty || user.isEmpty)
                .listRowBackground(Color.clear).listRowInsets(.init())
            }
        }
        .scrollContentBackground(.hidden)
        .task {
            let known = jf.me?.servers ?? []
            let servers = known.isEmpty ? await jf.suggestedServers() : known
            if home.isEmpty { home = servers.first ?? "" }
            if away.isEmpty, servers.count > 1 { away = servers[1] }
        }
    }

    private func signIn() {
        guard !busy else { return }
        busy = true
        problem = ""
        Task {
            do {
                try await jf.signIn(servers: [home, away], user: user.trimmingCharacters(in: .whitespaces), password: password)
                password = ""
                if adding { dismiss() }
            } catch { problem = error.localizedDescription }
            busy = false
        }
    }
}

struct AccountView: View {
    @State private var jf = Jellyfin.shared
    @State private var filterProblem = false
    @State private var auto = AutoMix.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Who's watching") {
                    ForEach(jf.accounts, id: \.userId) { person in
                        Button { if person != jf.me { dismiss(); jf.use(person) } } label: {
                            HStack {
                                Label(person.userName, systemImage: "person.crop.circle.fill")
                                Spacer()
                                if person == jf.me { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }.foregroundStyle(.primary)
                    }
                    NavigationLink { SignInView(adding: true) } label: { Label("Add someone", systemImage: "plus") }
                }
                LookSettings()
                Section {
                    Toggle("Hide explicit music", isOn: .init(get: { jf.hidesExplicit }, set: { on in
                        Task { do { try await jf.setHidesExplicit(on) } catch { filterProblem = true } }
                    }))
                } footer: { Text("Shared with the website. Pages already open update when you come back to them.") }
                Section {
                    Toggle("AutoMix", isOn: $auto.on)
                } footer: { Text("Blends each song into the next, like a DJ. Your server makes the mixes, and it takes a minute the first time two songs meet.") }
                Section { Button("Sign out", role: .destructive) { dismiss(); jf.signOut() } }
                Section { LabeledContent("Server", value: URL(string: jf.base)?.host() ?? jf.base) }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .alert("Couldn't save that. Try again in a minute.", isPresented: $filterProblem) {}
        }
    }
}

#if DEBUG
/// Signs in to a pretend server and presses play, for checking screens in the simulator. Not in the app that gets installed.
enum Rehearsal {
    @MainActor private static var ran = false
    @MainActor static func run() async {
        guard !ran else { return }
        ran = true
        let d = UserDefaults.standard, jf = Jellyfin.shared
        guard let server = d.string(forKey: "server"), server.hasPrefix("http://127.0.0.1") else { return }
        if jf.me == nil {
            do { try await jf.signIn(servers: [server], user: "tester", password: "tester") } catch { print("REHEARSAL sign in failed", error) }
        }
        while !jf.ready, !jf.unreachable { try? await Task.sleep(for: .milliseconds(300)) }
        if let album = d.string(forKey: "album"), let songs = try? await jf.items(["ParentId": album, "IncludeItemTypes": "Audio"]) {
            MusicPlayer.shared.play(songs)
            if d.bool(forKey: "save"), let page = try? await jf.item(album) { Downloads.shared.save(songs, from: page) }
            if d.double(forKey: "seek") > 0 {
                try? await Task.sleep(for: .seconds(2))
                MusicPlayer.shared.seek(to: d.double(forKey: "seek"))
                if songs.count > 1 { Task { await MixCheck.run(songs[0], songs[1]) } }
            }
        }
        if d.bool(forKey: "online") { // the first one fails for a few seconds, and must not be skipped
            MusicPlayer.shared.play(["abc", "abd"].map { OnlineSong(videoId: $0, title: "Online Tune", artists: ["Web Band"], duration: 8, explicit: false).item })
        }
        if jf.unreachable, !Downloads.shared.isEmpty { MusicPlayer.shared.play(Downloads.shared.songs) }
        if let film = d.string(forKey: "film"), let it = try? await jf.item(film) { VideoPlayer.shared.play(it) }
        if let part = d.string(forKey: "party") { await Together.shared.rehearse(part); return }
        for _ in 0..<20 {
            try? await Task.sleep(for: .seconds(5))
            NSLog("REHEARSAL saved %d waiting %d failed %d, mix %@", Downloads.shared.shelf.songs.count, Downloads.shared.shelf.waiting.count, Downloads.shared.failed, String(describing: AutoMix.shared.state))
            NSLog("REHEARSAL song %d playing %d at %.1f, film %@, problems: %@ / %@", MusicPlayer.shared.index, MusicPlayer.shared.playing ? 1 : 0, MusicPlayer.shared.time, VideoPlayer.shared.summary, MusicPlayer.shared.problem ?? "-", VideoPlayer.shared.problem ?? "-")
        }
    }
}
#endif
