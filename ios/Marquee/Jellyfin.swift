import Foundation
import Observation
import Security
import UIKit

// MARK: What Jellyfin sends back

struct ItemList: Decodable { var items: [Item]? }

struct UserData: Codable, Hashable {
    var playedPercentage: Double?
    var playbackPositionTicks: Int64?
    var played: Bool?
    var isFavorite: Bool?
    var unplayedItemCount: Int?
    var lastPlayedDate: String?
}

struct NamedItem: Codable, Hashable { var name: String?; var id: String? }

struct Item: Codable, Identifiable, Hashable {
    var id: String
    var name: String?
    var type: String?
    var collectionType: String?
    var overview: String?
    var productionYear: Int?
    var endDate: String?
    var premiereDate: String?
    var officialRating: String?
    var communityRating: Double?
    var criticRating: Double?
    var runTimeTicks: Int64?
    var genres: [String]?
    var tags: [String]?
    var taglines: [String]?
    var originalLanguage: String?
    var originalTitle: String?
    var path: String?
    var providerIds: [String: String?]?
    var locationType: String?
    var seriesId: String?
    var seriesName: String?
    var seasonId: String?
    var parentIndexNumber: Int?
    var indexNumber: Int?
    var childCount: Int?
    var artists: [String]?
    var albumArtist: String?
    var albumArtists: [NamedItem]?
    var artistItems: [NamedItem]?
    var people: [NamedItem]?
    var album: String?
    var albumId: String?
    var imageTags: [String: String]?
    var backdropImageTags: [String]?
    var parentBackdropItemId: String?
    var parentBackdropImageTags: [String]?
    var parentLogoItemId: String?
    var parentLogoImageTag: String?
    var parentThumbItemId: String?
    var parentThumbImageTag: String?
    var albumPrimaryImageTag: String?
    var seriesPrimaryImageTag: String?
    var userData: UserData?
    var mediaSources: [MediaSource]?
    /// Set for songs that come from YouTube Music instead of the library.
    var online: OnlineSong?

    static func == (a: Item, b: Item) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var title: String { name ?? "" }
    var imdb: String? { (providerIds?["Imdb"] ?? nil).flatMap { $0.isEmpty ? nil : $0 } }
    var seconds: Double { Double(runTimeTicks ?? 0) / 1e7 }
    var resumeSeconds: Double { Double(userData?.playbackPositionTicks ?? 0) / 1e7 }
    var isMusic: Bool { ["Audio", "MusicAlbum", "Playlist", "MusicArtist"].contains(type ?? "") }
    var artistLine: String { (artists ?? []).isEmpty ? (albumArtist ?? "") : artists!.joined(separator: ", ") }
    var episodeCode: String { "S\(parentIndexNumber.map(String.init) ?? "?"):E\(indexNumber.map(String.init) ?? "?")" }

    /// The same rule the website uses, so the family's explicit filter hides the same songs.
    var isExplicit: Bool {
        guard type == "Audio" || type == "MusicAlbum" else { return false }
        if online?.explicit == true { return true }
        let labels = ([officialRating ?? ""] + (tags ?? [])).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return labels.contains("explicit")
            || title.range(of: #"[(\[]explicit(?: version)?[)\]]$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

struct MediaSource: Codable, Hashable {
    var id: String?
    var eTag: String?
    var bitrate: Int?
    var supportsDirectPlay: Bool?
    var supportsDirectStream: Bool?
    var transcodingUrl: String?
    var defaultAudioStreamIndex: Int?
    var mediaStreams: [MediaStream]?

    var audio: [MediaStream] { (mediaStreams ?? []).filter { $0.type == "Audio" } }
    var subtitles: [MediaStream] { (mediaStreams ?? []).filter { $0.type == "Subtitle" } }
}

struct MediaStream: Codable, Hashable {
    var index: Int
    var type: String?
    var codec: String?
    var codecTag: String?
    var language: String?
    var title: String?
    var displayTitle: String?
    var isDefault: Bool?
    var isForced: Bool?
    var isExternal: Bool?
    var isTextSubtitleStream: Bool?

    var label: String { displayTitle ?? title ?? language ?? "Track \(index)" }
    var isEnglish: Bool { (language ?? "").lowercased().hasPrefix("en") }
    /// Soundtracks for blind viewers and commentaries, which nobody wants by default.
    var isExtra: Bool {
        "\(title ?? "") \(displayTitle ?? "")".replacingOccurrences(of: "_", with: " ")
            .range(of: #"\b(descriptions?|descriptive|described|commentar(y|ies)|narrat(ion|ed)|ad|dvs|visual(ly)?[ -]impair(ed|ment))\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }
}

struct PlaybackInfo: Decodable { var mediaSources: [MediaSource]?; var playSessionId: String? }

/// A song from Marquee's own music service.
struct OnlineSong: Codable, Hashable {
    var videoId: String
    var title: String?
    var artists: [String]?
    var album: String?
    var duration: Double?
    var thumb: String?
    var explicit: Bool?
    var clean: Bool?
    var artistId: String?
    var albumId: String?

    var item: Item {
        var it = Item(id: "yt:" + videoId)
        it.name = title
        it.type = "Audio"
        it.artists = artists
        it.album = album
        it.runTimeTicks = Int64((duration ?? 0) * 1e7)
        it.online = self
        return it
    }
}

/// An artist or an album from Marquee's own music service, which opens a page of its own.
struct OnlineCard: Decodable {
    var id: String
    var title: String?
    var kind: String?
    var thumb: String?
    var artist: String?
    var year: String?
    var explicit: Bool?

    var item: Item {
        var it = Item(id: "yt:" + id)
        it.name = title
        it.type = kind == "artist" ? "MusicArtist" : "MusicAlbum"
        it.albumArtist = artist?.isEmpty == false ? artist : nil
        it.productionYear = year.flatMap { Int($0) }
        it.online = OnlineSong(videoId: id, title: title, thumb: thumb, explicit: explicit)
        return it
    }
}

/// Everything on an online artist's or album's page.
struct OnlinePage: Decodable {
    var title: String?
    var artist: String?
    var thumb: String?
    var albums: [OnlineCard]?
    var singles: [OnlineCard]?
    var tracks: [OnlineSong]?
    var partial: Bool?
}

// MARK: From a song or an album to its artist and album

extension Item {
    /// The artists of a song or an album, as pages that can be opened.
    var artistPages: [Item] {
        if let online {
            guard let id = online.artistId, !id.isEmpty else { return [] }
            return [OnlineCard(id: id, title: online.artists?.first, kind: "artist").item]
        }
        guard type == "Audio" || type == "MusicAlbum" else { return [] }
        let people = type == "Audio" && artistItems?.isEmpty == false ? artistItems : albumArtists
        return (people ?? []).compactMap { person in
            guard let id = person.id else { return nil }
            var it = Item(id: id)
            it.name = person.name
            it.type = "MusicArtist"
            return it
        }
    }

    /// The album or single a song is on.
    var albumPage: Item? {
        guard type == "Audio" else { return nil }
        if let online {
            guard let id = online.albumId, !id.isEmpty else { return nil }
            return OnlineCard(id: id, title: online.album, kind: "album", thumb: online.thumb, artist: online.artists?.first).item
        }
        guard let albumId else { return nil }
        var it = Item(id: albumId)
        it.name = album
        it.type = "MusicAlbum"
        it.albumArtist = albumArtist
        it.imageTags = albumPrimaryImageTag.map { ["Primary": $0] }
        return it
    }

    /// A single is named after its song.
    var isSingle: Bool { album?.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
}

// MARK: Who is signed in

struct Account: Codable, Hashable {
    var servers: [String]
    var token: String
    var userId: String
    var userName: String
    var device: String
}

enum AccountStore {
    private static let key: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "marquee", kSecAttrAccount: "accounts"]

    static func load() -> [Account] {
        var query = key
        query[kSecReturnData] = true
        var out: AnyObject?
        var data = SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
        #if DEBUG
        data = data ?? UserDefaults.standard.data(forKey: "accounts") // the simulator's unsigned build has no keychain
        #endif
        return data.flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    static func save(_ accounts: [Account]) {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        SecItemDelete(key as CFDictionary)
        var new = key
        new[kSecValueData] = data
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(new as CFDictionary, nil)
        #if DEBUG
        if status != errSecSuccess { UserDefaults.standard.set(data, forKey: "accounts") }
        #else
        _ = status
        #endif
    }
}

struct Problem: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

// MARK: Talking to the server

@MainActor @Observable
final class Jellyfin {
    static let shared = Jellyfin()

    private(set) var accounts: [Account] = []
    /// The person using the app now: always the first saved account.
    var me: Account? { accounts.first }
    private(set) var base = ""
    private(set) var views: [Item] = []
    /// False until the settings that decide what may be shown are in.
    private(set) var ready = false
    private(set) var hidesExplicit = false
    private(set) var look = Look()
    private(set) var unreachable = false

    struct Look: Decodable { var theme = ""; var home = ""; var pals: [String]? }

    let host = UserDefaults.standard.string(forKey: "host") ?? "https://" + (Bundle.main.object(forInfoDictionaryKey: "MarqueeHost") as? String ?? "")
    private var service: String { host + "/api" }

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 25
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private static let decoder: JSONDecoder = {
        struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        let d = JSONDecoder()
        d.keyDecodingStrategy = .custom { path in
            let k = path.last!.stringValue
            return Key(stringValue: k.prefix(1).lowercased() + k.dropFirst())
        }
        return d
    }()

    private init() { accounts = AccountStore.load() }

    // MARK: Requests

    static func query(_ values: [String: Any?]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return values.compactMap { key, value -> String? in
            guard let value, "\(value)" != "" else { return nil }
            return key + "=" + ("\(value)".addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.sorted().joined(separator: "&")
    }

    private func authorization(token: String?, device: String) -> String {
        let model = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        return "MediaBrowser Client=\"Marquee\", Device=\"\(model)\", DeviceId=\"\(device)\", Version=\"2.0.0\"" + (token.map { ", Token=\"\($0)\"" } ?? "")
    }

    @discardableResult
    private func send(_ path: String, _ values: [String: Any?] = [:], method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 25) async throws -> Data {
        guard let me else { throw Problem("Sign in first.") }
        let query = Self.query(values)
        func attempt() async throws -> (Data, URLResponse) {
            guard let url = URL(string: base + path + (query.isEmpty ? "" : "?" + query)) else { throw Problem("That server address doesn't look right.") }
            var r = URLRequest(url: url)
            r.httpMethod = method
            r.timeoutInterval = timeout
            r.setValue(authorization(token: me.token, device: me.device), forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
            return try await session.data(for: r)
        }
        var result: (Data, URLResponse)
        do { result = try await attempt() } catch let error as URLError where error.code != .cancelled && method == "GET" {
            // Probably left home or came back: try the other address.
            guard await pickServer() else { throw Problem("Can't reach your server.") }
            result = try await attempt()
        }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { if self.me?.token == me.token { forget(me) }; throw Problem("You've been signed out.") }
        guard (200..<300).contains(status) else { throw Problem("The server answered with error \(status).") }
        return result.0
    }

    func get<T: Decodable>(_ path: String, _ values: [String: Any?] = [:]) async throws -> T {
        try Self.decoder.decode(T.self, from: await send(path, values))
    }

    /// Items the person may see: explicit music is dropped here, in one place, when the filter is on.
    func list(_ path: String, _ values: [String: Any?] = [:]) async throws -> [Item] {
        var values = values
        values["userId"] = me?.userId
        values["Fields"] = [values["Fields"] as? String, "Tags,ProductionYear"].compactMap { $0 }.joined(separator: ",")
        let data = try await send(path, values)
        let all = try (try? Self.decoder.decode(ItemList.self, from: data).items) ?? Self.decoder.decode([Item].self, from: data)
        return allowed(all)
    }

    func items(_ values: [String: Any?]) async throws -> [Item] {
        try await list("/Items", ["Recursive": true, "ImageTypeLimit": 1].merging(values) { $1 })
    }

    func allowed(_ items: [Item]) -> [Item] { hidesExplicit ? items.filter { !$0.isExplicit } : items }

    func item(_ id: String) async throws -> Item { try await get("/Items/\(id)", ["userId": me?.userId]) }

    func post(_ path: String, _ body: [String: Any]) async { _ = try? await send(path, method: "POST", body: body) }

    func setFavourite(_ on: Bool, _ id: String) async throws {
        try await send("/UserFavoriteItems/\(id)", ["userId": me?.userId], method: on ? "POST" : "DELETE")
    }
    func setWatched(_ on: Bool, _ id: String) async throws {
        try await send("/UserPlayedItems/\(id)", ["userId": me?.userId], method: on ? "POST" : "DELETE")
    }
    /// For whole files. The sign-in goes in a header, so it never ends up in a saved address.
    func fileRequest(_ path: String, _ values: [String: Any?]) -> URLRequest? {
        guard let me, !base.isEmpty, let url = URL(string: base + path + "?" + Self.query(values)) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 180)
        r.setValue(authorization(token: me.token, device: me.device), forHTTPHeaderField: "Authorization")
        return r
    }
    func playbackInfo(_ id: String, _ body: [String: Any]) async throws -> PlaybackInfo {
        try Self.decoder.decode(PlaybackInfo.self, from: await send("/Items/\(id)/PlaybackInfo", ["userId": me?.userId], method: "POST", body: body, timeout: 120)) // on-demand titles can take a minute to answer
    }
    func stopConverting(_ playSession: String) async {
        _ = try? await send("/Videos/ActiveEncodings", ["DeviceId": me?.device, "PlaySessionId": playSession], method: "DELETE")
    }

    // MARK: Marquee's own service (themes, filter, YouTube Music, subtitles)

    func serviceRequest(_ path: String, _ values: [String: Any?] = [:], method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 25) -> URLRequest? {
        let query = Self.query(values)
        guard let me, let url = URL(string: service + path + (query.isEmpty ? "" : "?" + query)) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = method
        r.setValue(me.token, forHTTPHeaderField: "X-Emby-Token")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        return r
    }

    private func serviceData(_ path: String, _ values: [String: Any?] = [:], method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 25) async throws -> Data {
        guard let r = serviceRequest(path, values, method: method, body: body, timeout: timeout) else { throw Problem("Sign in first.") }
        let (data, response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true else {
            throw Problem("The music service isn't answering right now.")
        }
        return data
    }

    func searchOnline(_ text: String) async throws -> [Item] {
        struct Answer: Decodable { var results: [OnlineSong]? }
        return allowed((try Self.decoder.decode(Answer.self, from: await serviceData("/search", ["q": text])).results ?? []).map(\.item))
    }

    enum OnlineKind: String { case artists, albums }

    func searchOnline(_ text: String, for kind: OnlineKind) async throws -> [Item] {
        struct Answer: Decodable { var results: [OnlineCard]? }
        return allowed((try Self.decoder.decode(Answer.self, from: await serviceData("/catalog", ["kind": kind.rawValue, "q": text])).results ?? []).map(\.item))
    }

    /// An artist with a long career takes the service a while to put together.
    func onlinePage(_ item: Item) async throws -> OnlinePage {
        try Self.decoder.decode(OnlinePage.self, from: await serviceData("/catalog", ["kind": item.type == "MusicArtist" ? "artist" : "album", "q": item.online?.videoId], timeout: 90))
    }

    /// Everything in the library that fits what was typed. An artist's name also brings their songs and albums, which Jellyfin's own search leaves out.
    func searchLibrary(_ text: String) async throws -> [Item] {
        async let films = items(["searchTerm": text, "Limit": 60, "IncludeItemTypes": "Movie,Series"])
        async let songs = items(["searchTerm": text, "Limit": 200, "IncludeItemTypes": "Audio"])
        async let albums = items(["searchTerm": text, "Limit": 60, "IncludeItemTypes": "MusicAlbum"])
        async let named = list("/Artists", ["searchTerm": text, "Limit": 30, "ImageTypeLimit": 1])
        let artists = (try? await named) ?? []
        var theirs: [Item] = []
        if !artists.isEmpty {
            let ids = artists.map(\.id).joined(separator: "|")
            async let sung = try? items(["ArtistIds": ids, "Limit": 500, "IncludeItemTypes": "Audio", "SortBy": "PlayCount,SortName", "SortOrder": "Descending,Ascending"])
            async let made = try? items(["AlbumArtistIds": ids, "Limit": 200, "IncludeItemTypes": "MusicAlbum", "SortBy": "ProductionYear,SortName", "SortOrder": "Descending,Ascending"])
            theirs = (await sung ?? []) + (await made ?? [])
        }
        let titled = try await films + songs + albums
        // Someone who types an artist's whole name wants their songs before songs that only mention them.
        let whole = artists.contains { $0.title.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        var seen = Set<String>()
        return (artists + (whole ? theirs + titled : titled + theirs)).filter { seen.insert($0.id).inserted }
    }

    func addToLibrary(_ song: OnlineSong) async throws {
        _ = try await serviceData("/add", method: "POST", body: [
            "videoId": song.videoId, "isExplicit": song.explicit ?? false, "isClean": song.clean ?? false,
            "title": song.title ?? "", "artist": song.artists?.first ?? "", "album": song.album ?? ""])
    }

    func setHidesExplicit(_ on: Bool) async throws {
        _ = try await serviceData("/music-filter", ["enabled": on ? "1" : "0"], method: "POST")
        hidesExplicit = on
        if let me { UserDefaults.standard.set(on, forKey: "filter:" + me.userId) }
    }

    // MARK: Starting up

    /// Home address first, then the one that works away from home.
    func pickServer() async -> Bool {
        for server in me?.servers ?? [] where await answers(server) {
            base = server
            unreachable = false
            return true
        }
        return false
    }

    private func answers(_ server: String) async -> Bool {
        guard let url = URL(string: server + "/System/Info/Public") else { return false }
        let r = try? await session.data(for: URLRequest(url: url, timeoutInterval: 4))
        return (r?.1 as? HTTPURLResponse)?.statusCode == 200
    }

    func start() async {
        guard let me else { return }
        ready = false
        Downloads.shared.open(me.userId)
        if Downloads.shared.isEmpty { unreachable = false } // otherwise the downloads stay on screen while it tries
        let saved = UserDefaults.standard
        hidesExplicit = saved.bool(forKey: "filter:" + me.userId)
        look = saved.data(forKey: "look:" + me.userId).flatMap { try? JSONDecoder().decode(Look.self, from: $0) } ?? Look()
        guard await pickServer() else { unreachable = true; return }
        struct Filter: Decodable { var enabled: Bool? }
        async let filter = try? serviceData("/music-filter", timeout: 4)
        async let theme = try? serviceData("/theme", timeout: 4)
        async let found = try? list("/UserViews")
        if let d = await filter, let on = try? JSONDecoder().decode(Filter.self, from: d).enabled {
            hidesExplicit = on
            saved.set(on, forKey: "filter:" + me.userId)
        }
        if let d = await theme, let l = try? JSONDecoder().decode(Look.self, from: d) {
            look = l
            saved.set(d, forKey: "look:" + me.userId)
        }
        views = await found ?? []
        if self.me == me { ready = true; await Downloads.shared.carryOn() }
    }

    /// The addresses the website's sign-in page is filled in with.
    func suggestedServers() async -> [String] {
        guard let url = URL(string: host + "/config.js"), let (data, _) = try? await session.data(from: url),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return ["home", "away"].compactMap { name in
            text.firstMatch(of: try! Regex("\\b\(name)[\"']?\\s*:\\s*[\"'](https?://[^\"']+)", as: (Substring, Substring).self)).map { String($0.1) }
        }
    }

    func signIn(servers: [String], user: String, password: String) async throws {
        let servers = servers.map { s -> String in
            var s = s.trimmingCharacters(in: .whitespacesAndNewlines)
            while s.hasSuffix("/") { s.removeLast() }
            return s.isEmpty || s.contains("://") ? s : "https://" + s
        }.filter { !$0.isEmpty }
        var found: String?
        for s in servers where found == nil { if await answers(s) { found = s } }
        guard let found, let url = URL(string: found + "/Users/AuthenticateByName") else { throw Problem("Can't reach the server at that address.") }
        // Two people on one phone need two device ids, or Jellyfin signs the first one out.
        let device = accounts.first { $0.userName.lowercased() == user.lowercased() }?.device ?? "mq-ios-" + UUID().uuidString.lowercased()
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue(authorization(token: nil, device: device), forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["Username": user, "Pw": password])
        let (data, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Problem(status == 401 ? "Wrong username or password." : "Sign in failed (error \(status)).") }
        struct Answer: Decodable { var accessToken: String; var user: NamedItem }
        let a = try Self.decoder.decode(Answer.self, from: data)
        use(Account(servers: servers, token: a.accessToken, userId: a.user.id ?? "", userName: a.user.name ?? user, device: device))
    }

    /// Makes this person the one using the app.
    func use(_ account: Account) {
        MusicPlayer.shared.stop()
        accounts = [account] + accounts.filter { $0.userId != account.userId }
        ready = false
        views = []
        AccountStore.save(accounts)
    }

    func signOut() {
        guard let me else { return }
        if let url = URL(string: base + "/Sessions/Logout") {
            var r = URLRequest(url: url)
            r.httpMethod = "POST"
            r.setValue(authorization(token: me.token, device: me.device), forHTTPHeaderField: "Authorization")
            session.dataTask(with: r).resume()
        }
        forget(me)
    }

    private func forget(_ account: Account) {
        MusicPlayer.shared.stop()
        accounts.removeAll { $0.userId == account.userId }
        ready = false
        views = []
        AccountStore.save(accounts)
    }

    // MARK: Pictures and streams

    enum Picture { case poster, wide, backdrop, logo }

    func picture(_ it: Item, _ kind: Picture, width: Int) -> URL? {
        if kind == .poster, let saved = Downloads.shared.picture(it) { return saved }
        func url(_ id: String?, _ type: String, _ tag: String?) -> URL? {
            guard let id, let tag else { return nil }
            return URL(string: "\(base)/Items/\(id)/Images/\(type)?\(type == "Backdrop" ? "maxWidth" : "fillWidth")=\(width)&quality=88&tag=\(tag)")
        }
        let own = url(it.id, "Primary", it.imageTags?["Primary"])
        let backdrop = url(it.id, "Backdrop", it.backdropImageTags?.first) ?? url(it.parentBackdropItemId, "Backdrop", it.parentBackdropImageTags?.first)
        let thumb = url(it.id, "Thumb", it.imageTags?["Thumb"]) ?? url(it.parentThumbItemId, "Thumb", it.parentThumbImageTag)
        switch kind {
        case .poster:
            if let online = it.online { return online.thumb.flatMap(URL.init(string:)) }
            return own ?? url(it.albumId, "Primary", it.albumPrimaryImageTag) ?? url(it.seriesId, "Primary", it.seriesPrimaryImageTag)
        case .wide: return it.type == "Episode" ? own ?? thumb ?? backdrop : thumb ?? backdrop ?? own
        case .backdrop: return backdrop
        case .logo: return url(it.id, "Logo", it.imageTags?["Logo"]) ?? url(it.parentLogoItemId, "Logo", it.parentLogoImageTag)
        }
    }

    // Links carry the sign-in as ApiKey: newer Jellyfin servers refuse the older api_key. Marquee's own service still uses api_key.

    /// `original` skips Jellyfin's choosing and takes the file as it is, for when the first way fails.
    /// `again` makes Marquee's own service look for the song afresh.
    func songURL(_ song: Item, original: Bool = false, again: Bool = false) -> URL? {
        guard let me else { return nil }
        if let online = song.online {
            let more: [String: Any?] = again ? ["retry": 1, "q": song.title + " " + (song.artists?.first ?? "")] : [:]
            return URL(string: "\(service)/stream/\(online.videoId)?" + Self.query(more.merging(["api_key": me.token]) { a, _ in a }))
        }
        if original { return URL(string: "\(base)/Audio/\(song.id)/stream?" + Self.query(["Static": true, "DeviceId": me.device, "ApiKey": me.token])) }
        // The original file when iOS can play it. Anything else (Opus, for one) arrives as AAC in pieces, so skipping around still works.
        return URL(string: "\(base)/Audio/\(song.id)/universal?" + Self.query([
            "UserId": me.userId, "DeviceId": me.device, "ApiKey": me.token, "MaxStreamingBitrate": 140_000_000,
            "Container": "mp3,aac,m4a|aac,m4a|alac,m4b|aac,flac,wav", "TranscodingContainer": "ts", "TranscodingProtocol": "hls",
            "AudioCodec": "aac", "AudioBitRate": 256_000, "EnableRedirection": false, "EnableRemoteMedia": false]))
    }

    func fileURL(_ id: String, _ source: MediaSource, _ playSession: String?) -> URL? {
        URL(string: "\(base)/Videos/\(id)/stream?" + Self.query([
            "Static": true, "MediaSourceId": source.id, "DeviceId": me?.device, "ApiKey": me?.token, "Tag": source.eTag, "PlaySessionId": playSession]))
    }
}

/// A line of lyrics, with its time when the song has them.
struct LyricLine: Hashable, Codable { var text: String; var start: Double? }

extension Jellyfin {
    /// The library's own lyrics first, then LRCLIB, as on the website.
    func lyrics(_ song: Item) async -> [LyricLine] {
        if let saved = Downloads.shared.lyrics(song) { return saved }
        struct Row: Decodable { var text: String?; var start: Int64? }
        struct Own: Decodable { var lyrics: [Row]? }
        var plain: [LyricLine] = []
        if song.online == nil, let own: Own = try? await get("/Audio/\(song.id)/Lyrics") {
            let rows = (own.lyrics ?? []).filter { !($0.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            plain = rows.map { LyricLine(text: $0.text ?? "", start: $0.start.map { Double($0) / 1e7 }) }
            if plain.contains(where: { ($0.start ?? 0) > 0 }) { return plain }
        }
        struct Found: Decodable { var syncedLyrics: String?; var plainLyrics: String? }
        let artist = song.artists?.first ?? song.albumArtist ?? ""
        let query = Self.query(["track_name": song.title, "artist_name": artist, "album_name": song.album, "duration": song.seconds > 0 ? Int(song.seconds.rounded()) : nil])
        if let url = URL(string: "https://lrclib.net/api/get?" + query),
           let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5)),
           let found = try? JSONDecoder().decode(Found.self, from: data) {
            let timed = Self.parse(lrc: found.syncedLyrics ?? "")
            if !timed.isEmpty { return timed }
            if plain.isEmpty { plain = (found.plainLyrics ?? "").split(separator: "\n").map { LyricLine(text: String($0)) } }
        }
        return plain.map { LyricLine(text: $0.text) }
    }

    static func parse(lrc: String) -> [LyricLine] {
        let stamp = /\[(\d+):(\d+(?:\.\d+)?)\]/
        return lrc.split(whereSeparator: \.isNewline).flatMap { line -> [LyricLine] in
            let words = line.replacing(stamp, with: "").trimmingCharacters(in: .whitespaces)
            guard !words.isEmpty else { return [] }
            return line.matches(of: stamp).map { LyricLine(text: words, start: (Double($0.1) ?? 0) * 60 + (Double($0.2) ?? 0)) }
        }.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
    }
}

// MARK: Spotify imports

struct SpotifySummary: Decodable, Identifiable {
    let id: String
    let name: String
    let image: String?
    let count: Int
    let kind: String?
}

struct SpotifyList: Decodable, Identifiable {
    struct Track: Decodable {
        let title: String
        let artists: [String]?
        let lib: String?
        let yt: OnlineSong?
    }
    let id: String
    let name: String
    let image: String?
    let tracks: [Track]
    let maybeMore: Bool?
    var jf: String?
    var url: String?
    // Preserve the web client's full record, including fields this app doesn't display.
    var record: Data?
    var songs: [Item] = []
    var missing: [Track] = []
    var hidden = 0

    enum CodingKeys: String, CodingKey { case id, name, image, tracks, maybeMore, jf, url }

    static func accepts(_ input: String) -> Bool {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.range(of: #"^(?:https://(?:spotify\.link|spotify\.app\.link)/[\w-]+|(?:https://open\.spotify\.com/(?:intl-[\w-]+/|embed/)?(?:album|playlist)/|spotify:(?:album|playlist):)[a-zA-Z0-9]{22})/?(?:[?#]\S*)?$"#, options: .regularExpression) != nil
    }
}

extension Jellyfin {
    func spotifyImports() async throws -> [SpotifySummary] {
        struct Response: Decodable { let imports: [SpotifySummary] }
        return try JSONDecoder().decode(Response.self, from: await serviceData("/imports")).imports
    }

    private func importPath(_ id: String) throws -> String {
        guard id.range(of: "^[A-Za-z0-9]{1,40}$", options: .regularExpression) != nil else { throw Problem("Invalid playlist ID.") }
        return "/imports/" + id
    }

    func removeImport(_ id: String) async throws {
        _ = try await serviceData(importPath(id), method: "DELETE")
    }

    func spotifyList(saved id: String? = nil, link: String? = nil) async throws -> SpotifyList {
        guard let owner = me else { throw Problem("Sign in first.") }
        let data: Data
        if let link, SpotifyList.accepts(link) {
            data = try await serviceData("/import/spotify", method: "POST", body: ["url": link], timeout: 180)
        } else if let id {
            data = try await serviceData(importPath(id))
        } else { throw Problem("Paste a public Spotify playlist or album link.") }
        var result = try JSONDecoder().decode(SpotifyList.self, from: data)
        guard id == nil || id == result.id else { throw Problem("The playlist changed.") }
        result.record = data
        if let link { result.url = link }
        var library: [String: Item] = [:]
        let ids = result.tracks.compactMap(\.lib)
        for start in stride(from: 0, to: ids.count, by: 100) {
            try Task.checkCancellation()
            guard me == owner else { throw CancellationError() }
            let batch = ids.dropFirst(start).prefix(100).joined(separator: ",")
            let page: ItemList = try await get("/Items", ["userId": owner.userId, "Ids": batch, "Fields": "MediaSources,Tags"])
            for item in page.items ?? [] where item.type == "Audio" { library[item.id] = item }
        }
        guard me == owner else { throw CancellationError() }
        for track in result.tracks {
            if let item = track.lib.flatMap({ library[$0] }) ?? track.yt?.item {
                if hidesExplicit && item.isExplicit { result.hidden += 1 }
                else { result.songs.append(item) }
            } else { result.missing.append(track) }
        }
        return result
    }

    func saveImport(_ value: SpotifyList) async throws -> Bool {
        guard let owner = me, let data = value.record,
              var body = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem("Open this playlist again.") }
        let path = try importPath(value.id)
        let ids = allowed(value.songs).filter { $0.online == nil }.map(\.id)
        var playlist = value.jf
        var synced = true
        do {
            if !ids.isEmpty {
                if let id = playlist, !id.isEmpty {
                    guard id.range(of: "^[A-Fa-f0-9-]+$", options: .regularExpression) != nil else { throw Problem("Invalid Jellyfin ID.") }
                    let route = "/Playlists/\(id)/Items"
                    let current: ItemList = try await get(route, ["userId": owner.userId])
                    var seen = Set((current.items ?? []).map(\.id))
                    let add = ids.filter { seen.insert($0).inserted }
                    guard me == owner else { throw CancellationError() }
                    if !add.isEmpty { _ = try await send(route, ["userId": owner.userId, "ids": add.joined(separator: ",")], method: "POST") }
                } else {
                    struct Created: Decodable { let id: String }
                    let created = try await send("/Playlists", method: "POST", body: ["Name": value.name, "Ids": ids, "UserId": owner.userId, "MediaType": "Audio"])
                    playlist = try Self.decoder.decode(Created.self, from: created).id
                }
            }
        } catch { synced = false }
        guard me == owner else { throw CancellationError() }
        body["jf"] = playlist ?? ""
        body["url"] = value.url
        _ = try await serviceData(path, method: "PUT", body: body)
        return synced
    }
}
