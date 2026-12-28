import SwiftUI

// MARK: The lists

/// Film collections in the order to watch them, from the same hand-written lists as the website (`ios/collections.mjs` copies them).
/// Films the person doesn't have are left out, and a collection needs two to show.
struct FilmCollection: Identifiable, Hashable {
    struct Film: Hashable { var key: String; var name: String?; var year: Int?; var imdb: String? }
    enum Entry: Hashable { case heading(String), film(Film) }
    struct Order: Hashable { var name: String; var entries: [Entry] }

    let id: String, name: String, also: String, orders: [Order], big: Bool
    var films: [Film] {
        var seen = Set<Film>()
        return orders.flatMap(\.entries).compactMap { if case .film(let f) = $0, seen.insert(f).inserted { f } else { nil } }
    }

    static let all: [FilmCollection] = {
        struct File: Decodable {
            struct F: Decodable { var name: String; var year: Int; var imdb: String? }
            struct O: Decodable { var name: String; var films: [String] }
            struct S: Decodable { var id: String; var name: String; var also: String; var orders: [O] }
            struct M: Decodable { var name: String; var films: [String] }
            var films: [F]; var sets: [S]; var more: [M]
        }
        guard let url = Bundle.main.url(forResource: "Collections", withExtension: "json"), let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        var byName: [String: Film] = [:], byId: [String: Film] = [:]
        for f in file.films {
            // "Superman (1978)" and "Superman (2025)" only tell the list's entries apart.
            let film = Film(key: f.imdb ?? "\(f.name)\(f.year)", name: f.name.replacingOccurrences(of: #" \(\d{4}\)$"#, with: "", options: .regularExpression), year: f.year, imdb: f.imdb)
            byName[f.name] = film
            if let i = f.imdb { byId[i] = film }
        }
        return file.sets.map { s in
            FilmCollection(id: s.id, name: s.name, also: s.also, orders: s.orders.map { o in
                Order(name: o.name, entries: o.films.compactMap { $0.hasPrefix("# ") ? .heading(String($0.dropFirst(2))) : byName[$0].map(Entry.film) })
            }, big: true)
        } + file.more.map { m in
            FilmCollection(id: m.name.folded.replacingOccurrences(of: " ", with: "-"), name: m.name, also: "",
                           orders: [Order(name: "Release order", entries: m.films.map { .film(byId[$0] ?? Film(key: $0, imdb: $0)) })], big: false)
        }
    }()

    /// "spiderman", "spider man collection" and "007" all find theirs.
    static func matching(_ text: String) -> [FilmCollection] {
        let q = text.folded.replacingOccurrences(of: #"\b(the|collections?|films?|movies?|series|in order|order)\b"#, with: "", options: .regularExpression).replacingOccurrences(of: " ", with: "")
        guard q.count > 2 else { return [] }
        func fits(_ words: String) -> Bool {
            let w = words.split(separator: " ")
            return w.indices.contains { w[$0...].joined().hasPrefix(q) }
        }
        return all.filter { fits($0.name.folded.replacingOccurrences(of: #"\bthe\b"#, with: "", options: .regularExpression)) || fits($0.also) }
    }
}

extension String {
    /// Letters and numbers only, without accents or capitals, for comparing names.
    var folded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "$", with: "s").replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "['’‘`´]", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
}

// MARK: Which of them are in the library

struct LoadedCollection: Identifiable {
    struct Step: Identifiable { var id: String; var heading: String?; var item: Item?; var number = 0 }
    let set: FilmCollection
    let have: [String: Item]
    let missing: [String]
    var id: String { self.set.id }
    var items: [Item] { self.set.films.compactMap { have[$0.key] } }
    var seen: Int { items.filter { $0.userData?.played == true }.count }

    /// The films to show for one running order, without headings that have nothing under them.
    func steps(_ order: FilmCollection.Order) -> [Step] {
        var out: [Step] = [], n = 0
        for entry in order.entries {
            switch entry {
            case .heading(let h):
                if out.last?.heading != nil { out.removeLast() }
                out.append(Step(id: "#" + h, heading: h))
            case .film(let f): if let it = have[f.key] { n += 1; out.append(Step(id: f.key, item: it, number: n)) }
            }
        }
        if out.last?.heading != nil { out.removeLast() }
        return out
    }

    /// The film stopped halfway through, or the first one not watched, or the first again.
    func next(_ order: FilmCollection.Order) -> Item? {
        let l = steps(order).compactMap(\.item)
        return l.filter { $0.resumeSeconds > 0 }.max { ($0.userData?.lastPlayedDate ?? "") < ($1.userData?.lastPlayedDate ?? "") } ?? l.first { $0.userData?.played != true } ?? l.first
    }
}

@MainActor
final class CollectionIndex {
    static let shared = CollectionIndex()
    /// A film in the lists -> its copies in the library, the ones stored on the server first.
    private struct Saved: Codable { var at: Date; var map: [String: [String]] }
    private var current: (user: String, at: Date, job: Task<[String: [String]], Error>)?

    /// Asks for every film's name and number once an hour at most.
    func map(fresh: Bool = false) async throws -> [String: [String]] {
        let jf = Jellyfin.shared, user = jf.me?.userId ?? "", key = "collections:" + user
        if !fresh {
            if let c = current, c.user == user, c.at.timeIntervalSinceNow > -3600 { return try await c.job.value }
            if let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(Saved.self, from: d), s.at.timeIntervalSinceNow > -3600 { return s.map }
        }
        let job = Task {
            let films = try await jf.items(["IncludeItemTypes": "Movie", "Fields": "ProviderIds,Path,OriginalTitle", "EnableImages": false, "EnableUserData": false,
                                            "EnableTotalRecordCount": false, "CollapseBoxSetItems": false])
            let map = await Task.detached { Self.find(films) }.value
            if let d = try? JSONEncoder().encode(Saved(at: .now, map: map)) { UserDefaults.standard.set(d, forKey: key) }
            return map
        }
        current = (user, .now, job)
        do { return try await job.value } catch { current = nil; throw error }
    }

    nonisolated private static func find(_ films: [Item]) -> [String: [String]] {
        typealias Copy = (id: String, stored: Bool, year: Int)
        var ids: [String: [Copy]] = [:], names: [String: [Copy]] = [:]
        for it in films {
            let path = it.path ?? "", copy: Copy = (it.id, !path.hasSuffix(".strm") && !path.contains(".marquee-vod"), it.productionYear ?? 0)
            if let i = it.imdb { ids[i, default: []].append(copy) }
            for n in Set([it.title.folded, (it.originalTitle ?? "").folded]) where !n.isEmpty { names[n, default: []].append(copy) }
        }
        var out: [String: [String]] = [:]
        for f in Set(FilmCollection.all.flatMap(\.films)) {
            var l = f.imdb.flatMap { ids[$0] } ?? []
            if l.isEmpty, let n = f.name { l = (names[n.folded] ?? []).filter { abs($0.year - (f.year ?? 0)) <= 1 } }
            if !l.isEmpty { out[f.key] = l.filter(\.stored).map(\.id) + l.filter { !$0.stored }.map(\.id) }
        }
        return out
    }

    /// Fills in the films of some collections, with what has been watched. Two copies of a film count once, and watching either counts.
    func load(_ sets: [FilmCollection], everything: Bool = false, again: Bool = false) async throws -> [LoadedCollection] {
        let jf = Jellyfin.shared, map = try await map(fresh: again)
        let want = Array(Set(sets.flatMap(\.films).flatMap { map[$0.key] ?? [] }))
        var got: [String: Item] = [:]
        for from in stride(from: 0, to: want.count, by: 100) {
            for it in try await jf.items(["Ids": want[from..<min(from + 100, want.count)].joined(separator: ","), "Fields": "Genres", "EnableImageTypes": "Primary,Backdrop",
                                          "EnableTotalRecordCount": false, "CollapseBoxSetItems": false]) { got[it.id] = it }
        }
        // Titles were moved or replaced since the list was made: make it again, once.
        if !again, got.count < want.count { return try await load(sets, everything: everything, again: true) }
        let kids = jf.look.home == "kids" && !everything
        func film(_ f: FilmCollection.Film) -> Item? {
            let l = (map[f.key] ?? []).compactMap { got[$0] }
            guard var best = l.first(where: { $0.resumeSeconds > 0 }) ?? l.first, !kids || l.contains(where: { KidsHomeView.level($0) != nil }) else { return nil }
            if best.resumeSeconds == 0, l.contains(where: { $0.userData?.played == true }) { best.userData?.played = true }
            return best
        }
        return sets.map { set in
            let films = set.films
            return LoadedCollection(set: set, have: Dictionary(films.compactMap { f in film(f).map { (f.key, $0) } }) { a, _ in a },
                                    missing: films.filter { map[$0.key] == nil }.compactMap(\.name))
        }.filter { $0.have.count > 1 }
    }
}

// MARK: Showing them

struct CollectionCard: View {
    let collection: LoadedCollection
    var width: CGFloat?
    @Environment(\.theme) private var theme

    var body: some View {
        let items = collection.items, back = items.first { $0.backdropImageTags?.isEmpty == false && $0.userData?.played != true } ?? items.first { $0.backdropImageTags?.isEmpty == false }
        let fan = collection.steps(collection.set.orders[0]).compactMap(\.item).prefix(3)
        NavigationLink(value: Extra.collection(collection.id)) {
            VStack(alignment: .leading, spacing: 5) {
                Group { if let back { Artwork(item: back, kind: .backdrop, width: 560) } else { theme.panel } }
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(.black.opacity(0.35))
                    .overlay {
                        HStack(spacing: -18) {
                            ForEach(Array(fan.enumerated()), id: \.offset) { n, it in
                                Artwork(item: it, kind: .poster, width: 200).frame(width: 58, height: 87).clipShape(.rect(cornerRadius: 7)).shadow(radius: 5)
                                    .rotationEffect(.degrees(Double(n * 2 - (fan.count - 1)) * 4)).zIndex(n == 1 ? 1 : 0)
                            }
                        }
                    }
                    .overlay(alignment: .bottom) { if collection.seen > 0 { ProgressView(value: Double(collection.seen), total: Double(items.count)).padding(8) } }
                    .lookFrame(corner: 12, seed: collection.id.count)
                Text(collection.set.name).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(Self.facts(collection)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: width).contentShape(.rect)
        }.buttonStyle(.plain)
    }

    static func facts(_ c: LoadedCollection) -> String {
        "\(c.have.count) films" + (c.seen == 0 ? "" : c.seen == c.have.count ? " · all watched" : " · \(c.seen) watched")
    }
}

/// The row on Home, and the one in Search when `text` is given.
struct CollectionsRow: View {
    var text: String?
    @State private var found: [LoadedCollection] = []
    @State private var video = VideoPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !found.isEmpty {
                RowTitle(title: "Collections", more: text == nil ? .collections : nil)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) { ForEach(found) { CollectionCard(collection: $0, width: 230) } }.padding(.horizontal, 18).scrollTargetLayout()
                }.scrollTargetBehavior(.viewAligned)
            }
        }
        .frame(minHeight: 1) // lazy lists never show an empty view, and then it would never load
        .task(id: "\(text ?? "")\(video.closed)") {
            if text != nil { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            // The little ones' films are mostly in the smaller series, so look at all of them there.
            let sets = text.map(FilmCollection.matching) ?? (Jellyfin.shared.look.home == "kids" ? FilmCollection.all : FilmCollection.all.filter(\.big))
            let l = sets.isEmpty ? [] : (try? await CollectionIndex.shared.load(text == nil ? sets : Array(sets.prefix(8)))) ?? found
            if !Task.isCancelled { found = Array(l.prefix(24)) }
        }
    }
}

struct CollectionsPage: View {
    @State private var all: [LoadedCollection]?
    @State private var everything = false
    @State private var problem: String?
    private let kids = Jellyfin.shared.look.home == "kids"

    var body: some View {
        ScrollView {
            if let all {
                if kids {
                    Picker("Show", selection: $everything) { Text("For little ones").tag(false); Text("Show all").tag(true) }.pickerStyle(.segmented).padding(.horizontal, 18).padding(.bottom, 8)
                }
                VStack(alignment: .leading, spacing: 28) {
                    grid(all.filter(\.set.big))
                    let rest = all.filter { !$0.set.big }.sorted { Self.sortName($0).localizedStandardCompare(Self.sortName($1)) == .orderedAscending }
                    if !rest.isEmpty { RowTitle(title: "More series"); grid(rest) }
                }.padding(.bottom, 24)
                if all.isEmpty { ContentUnavailableView("No collections yet", systemImage: "square.stack", description: Text("They appear once there are two films from the same series.")) }
            } else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else { Loading().padding(.top, 200) }
        }
        .navigationTitle("Collections")
        .task(id: everything) { await load() }
    }

    private func grid(_ l: [LoadedCollection]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 280), spacing: 14, alignment: .top)], spacing: 18) { ForEach(l) { CollectionCard(collection: $0) } }.padding(.horizontal, 18)
    }
    private static func sortName(_ c: LoadedCollection) -> String { c.set.name.replacingOccurrences(of: "^(The|A) ", with: "", options: .regularExpression) }

    private func load() async {
        do { all = try await CollectionIndex.shared.load(FilmCollection.all, everything: everything); problem = nil }
        catch { if all == nil, !Task.isCancelled { problem = error.localizedDescription } }
    }
}

struct CollectionPage: View {
    let set: FilmCollection
    @State private var loaded: LoadedCollection?
    @State private var order = ""
    @State private var problem: String?
    @State private var video = VideoPlayer.shared
    @Environment(\.theme) private var theme
    private var saved: String { "order:\(Jellyfin.shared.me?.userId ?? ""):\(set.id)" }

    var body: some View {
        ScrollView {
            if let c = loaded {
                let run = set.orders.first { $0.name == order } ?? set.orders[0]
                VStack(alignment: .leading, spacing: 18) {
                    header(c, run)
                    if set.orders.count > 1 {
                        Picker("Order", selection: $order) { ForEach(set.orders, id: \.name) { Text($0.name).tag($0.name) } }
                            .pickerStyle(.segmented).padding(.horizontal, 18)
                            .onChange(of: order) { UserDefaults.standard.set(order, forKey: saved) }
                    }
                    films(c, run)
                    if !c.missing.isEmpty, Jellyfin.shared.look.home != "kids" {
                        Text("Not in your library: " + c.missing.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 18)
                    }
                }.padding(.bottom, 24)
            } else if let problem { LoadProblem(text: problem) { Task { await load() } } }
            else { Loading().padding(.top, 240) }
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: video.closed) { await load() }
    }

    @ViewBuilder private func header(_ c: LoadedCollection, _ run: FilmCollection.Order) -> some View {
        if let next = c.next(run) {
            let all = c.seen == c.have.count, back = ([next] + c.items).first { $0.backdropImageTags?.isEmpty == false }
            Group { if let back { Artwork(item: back, kind: .backdrop, width: 1280) } else { theme.panel } }
                .containerRelativeFrame(.vertical) { height, _ in max(280, height * 0.4) }
                .overlay { LinearGradient(colors: [.clear, theme.background], startPoint: .center, endPoint: .bottom) }
            VStack(alignment: .leading, spacing: 10) {
                Text(set.name).font(.largeTitle.weight(.heavy))
                Text(CollectionCard.facts(c)).font(.subheadline).foregroundStyle(.secondary)
                Button { video.play(next) } label: {
                    Label("\(next.resumeSeconds > 0 ? "Resume" : all ? "Start again:" : "Play") \(next.title)", systemImage: "play.fill").lineLimit(1).fontWeight(.semibold).padding(.horizontal, 8).padding(.vertical, 5)
                }.glassButton(prominent: true)
            }.padding(.horizontal, 18)
        }
    }

    @ViewBuilder private func films(_ c: LoadedCollection, _ run: FilmCollection.Order) -> some View {
        let next = c.seen == c.have.count ? nil : c.next(run)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(sections(c.steps(run)), id: \.name) { part in
                Section {
                    ForEach(part.steps) { step in
                        if let it = step.item {
                            CardLink(item: it)
                                .overlay(alignment: .topLeading) {
                                    Text("\(step.number)").font(.system(.footnote, design: .rounded, weight: .heavy)).foregroundStyle(it == next ? .white : .primary)
                                        .frame(minWidth: 26, minHeight: 26).background(it == next ? AnyShapeStyle(.tint) : AnyShapeStyle(.regularMaterial), in: .circle).padding(6)
                                        .allowsHitTesting(false).accessibilityHidden(true)
                                }
                        }
                    }
                } header: { if !part.name.isEmpty { Text(part.name).font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).accessibilityAddTraits(.isHeader) } }
            }
        }.padding(.horizontal, 18)
    }

    private func sections(_ steps: [LoadedCollection.Step]) -> [(name: String, steps: [LoadedCollection.Step])] {
        var out: [(name: String, steps: [LoadedCollection.Step])] = []
        for s in steps {
            if let h = s.heading { out.append((h, [])) } else {
                if out.isEmpty { out.append(("", [])) }
                out[out.count - 1].steps.append(s)
            }
        }
        return out
    }

    private func load() async {
        if order.isEmpty { order = UserDefaults.standard.string(forKey: saved).flatMap { s in set.orders.contains { $0.name == s } ? s : nil } ?? set.orders[0].name }
        do {
            // Opened from "Show all" in the children's home, it may hold only films that home leaves out.
            var l = try await CollectionIndex.shared.load([set])
            if l.isEmpty { l = try await CollectionIndex.shared.load([set], everything: true) }
            guard let first = l.first else { throw Problem("None of these films are here yet.") }
            loaded = first
            problem = nil
        } catch { if loaded == nil, !Task.isCancelled { problem = error.localizedDescription } }
    }
}

/// On a film's own page: the collections it belongs to.
struct CollectionChips: View {
    let item: Item
    @State private var sets: [FilmCollection] = []
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(sets) { s in NavigationLink(value: Extra.collection(s.id)) { Label(s.name, systemImage: "square.stack") }.glassButton() } }
        }
        .scrollClipDisabled().font(.footnote)
        .frame(height: sets.isEmpty ? 0 : nil)
        .task(id: item.id) {
            guard item.type == "Movie", let map = try? await CollectionIndex.shared.map() else { return }
            sets = FilmCollection.all.filter { s in s.films.contains { map[$0.key]?.contains(item.id) == true } && s.films.filter { map[$0.key] != nil }.count > 1 }
        }
    }
}
