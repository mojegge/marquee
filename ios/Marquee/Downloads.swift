import AVFoundation
import Observation
import SwiftUI

// MARK: Getting a whole song as one file

/// Songs as whole files: for keeping on the phone, and for Auto Mix, which has to line songs up exactly.
enum SongFile {
    static let tries = 2

    /// The original when iOS can play it, otherwise an MP3 made by the server. The second try always asks for a conversion.
    @MainActor static func request(_ song: Item, attempt: Int) -> URLRequest? {
        let jf = Jellyfin.shared
        if let online = song.online {
            let again: [String: Any?] = attempt == 0 ? [:] : ["retry": 1, "q": song.title + " " + (song.artists?.first ?? "")]
            return jf.serviceRequest("/stream/" + online.videoId, again, timeout: 120)
        }
        // Its own device name, so the server never mixes it up with the song that is playing.
        let device = (jf.me?.device ?? "") + "-files"
        if attempt > 0 {
            return jf.fileRequest("/Audio/\(song.id)/stream.mp3", ["DeviceId": device, "Static": false, "AudioCodec": "mp3", "AudioBitRate": 320_000, "MaxAudioChannels": 2])
        }
        return jf.fileRequest("/Audio/\(song.id)/universal", [
            "UserId": jf.me?.userId, "DeviceId": device, "MaxStreamingBitrate": 140_000_000, "Container": "mp3,aac,m4a|aac,m4a|alac,m4b|aac,flac,wav",
            "TranscodingContainer": "mp3", "TranscodingProtocol": "http", "AudioCodec": "mp3", "AudioBitRate": 320_000,
            "EnableRedirection": false, "EnableRemoteMedia": false])
    }

    /// What a file really is, whatever the server called it. Nil for anything that isn't a song, such as an error page.
    static func kind(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url), let head = try? handle.read(upToCount: 12), head.count == 12 else { return nil }
        try? handle.close()
        let b = [UInt8](head)
        if b.starts(with: Array("fLaC".utf8)) { return "flac" }
        if b.starts(with: Array("RIFF".utf8)) { return "wav" }
        if b[4...].starts(with: Array("ftyp".utf8)) { return "m4a" }
        if b.starts(with: Array("ID3".utf8)) { return "mp3" }
        if b[0] == 0xFF, b[1] & 0xF6 == 0xF0 { return "aac" }
        if b[0] == 0xFF, b[1] & 0xE0 == 0xE0 { return "mp3" }
        return nil
    }

    static func name(_ id: String) -> String { id.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined() }

    static func asset(_ url: URL) -> AVURLAsset { AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]) }

    /// False when the end is missing, for example after a dropped connection.
    static func whole(_ url: URL, _ song: Item) async -> Bool {
        guard let length = try? await asset(url).load(.duration).seconds, length > 0 else { return false }
        return song.seconds <= 0 || length > song.seconds * 0.95 - 2
    }
}

// MARK: Songs kept on this phone

/// Songs saved to play without a connection. Every person on the phone has their own.
@MainActor @Observable
final class Downloads {
    static let shared = Downloads()
    static let session = "marquee.songs"

    struct Song: Codable { var item: Item; var file: String; var bytes: Int64; var when: Date; var alone: Bool }
    /// An album or a playlist.
    struct Collection: Codable, Identifiable { var item: Item; var songs: [String]; var id: String { item.id } }
    struct Waiting: Codable { var item: Item; var alone: Bool }
    struct Shelf: Codable {
        var songs: [String: Song] = [:]
        var collections: [Collection] = []
        var waiting: [String: Waiting] = [:]
    }

    private(set) var shelf = Shelf()
    private(set) var failed = 0
    /// How many were asked for since nothing was waiting, for "3 of 12".
    private(set) var batch = 0
    @ObservationIgnored private var owner = ""
    @ObservationIgnored private let courier = Courier()
    @ObservationIgnored private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.session)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.httpMaximumConnectionsPerHost = 2
        c.timeoutIntervalForRequest = 180
        return URLSession(configuration: c, delegate: courier, delegateQueue: nil)
    }()
    /// For when iOS won't download in the background: the same, but only while the app is running.
    @ObservationIgnored private lazy var plain: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 2
        c.timeoutIntervalForRequest = 180
        return URLSession(configuration: c, delegate: courier, delegateQueue: nil)
    }()
    @ObservationIgnored private var background = true
    private func allTasks() async -> [URLSessionTask] { await session.allTasks + plain.allTasks }

    var isEmpty: Bool { shelf.songs.isEmpty }
    var songs: [Item] { Jellyfin.shared.allowed(shelf.songs.values.sorted { $0.when > $1.when }.map(\.item)) }
    var bytes: Int64 { shelf.songs.values.reduce(0) { $0 + $1.bytes } }

    func has(_ song: Item) -> Bool { shelf.songs[song.id] != nil }
    func isWaiting(_ song: Item) -> Bool { shelf.waiting[song.id] != nil }
    func collection(_ id: String) -> Collection? { shelf.collections.first { $0.id == id } }
    func songs(in c: Collection) -> [Item] { Jellyfin.shared.allowed(c.songs.compactMap { shelf.songs[$0]?.item }) }

    func file(_ song: Item) -> URL? {
        guard let saved = shelf.songs[song.id] else { return nil }
        let url = Self.folder(owner).appending(path: saved.file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Where things are

    nonisolated static func folder(_ owner: String) -> URL {
        var url = URL.applicationSupportDirectory.appending(path: "Songs/" + SongFile.name(owner), directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }
    private static func read(_ owner: String) -> Shelf {
        (try? Data(contentsOf: folder(owner).appending(path: "shelf.json"))).flatMap { try? JSONDecoder().decode(Shelf.self, from: $0) } ?? Shelf()
    }
    private static func write(_ shelf: Shelf, _ owner: String) {
        guard !owner.isEmpty, let data = try? JSONEncoder().encode(shelf) else { return }
        try? data.write(to: folder(owner).appending(path: "shelf.json"), options: .atomic)
    }

    /// Songs on an album share one picture.
    private static func artName(_ song: Item) -> String { "art-" + SongFile.name(song.type == "Audio" ? song.albumId ?? song.id : song.id) + ".jpg" }
    func picture(_ item: Item) -> URL? {
        guard item.isMusic, !isEmpty else { return nil }
        let url = Self.folder(owner).appending(path: Self.artName(item))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    private static func lyricsName(_ id: String) -> String { "lyrics-" + SongFile.name(id) + ".json" }
    func lyrics(_ song: Item) -> [LyricLine]? {
        guard has(song), let data = try? Data(contentsOf: Self.folder(owner).appending(path: Self.lyricsName(song.id))) else { return nil }
        return try? JSONDecoder().decode([LyricLine].self, from: data)
    }

    /// Called when somebody signs in, or the app opens.
    func open(_ person: String?) {
        guard owner != person ?? "" else { return }
        owner = person ?? ""
        failed = 0
        shelf = owner.isEmpty ? Shelf() : Self.read(owner)
        batch = shelf.waiting.count
        _ = session // picks up what finished while the app was closed
    }

    // MARK: Saving

    func save(_ songs: [Item], from collection: Item? = nil) {
        guard !owner.isEmpty else { return }
        let songs = Jellyfin.shared.allowed(songs).filter { $0.type == "Audio" }
        guard !songs.isEmpty else { return }
        if shelf.waiting.isEmpty { batch = 0; failed = 0 }
        if let collection {
            shelf.collections.removeAll { $0.id == collection.id }
            shelf.collections.insert(Collection(item: Self.slim(collection), songs: songs.map(\.id)), at: 0)
        } else {
            for s in songs { shelf.songs[s.id]?.alone = true }
        }
        var new: [Item] = []
        for s in songs where !has(s) && !isWaiting(s) {
            let s = Self.slim(s)
            shelf.waiting[s.id] = Waiting(item: s, alone: collection == nil)
            new.append(s)
        }
        batch += new.count
        store()
        for s in new { fetch(s, attempt: 0) }
        extras(collection.map { [$0] + new } ?? new)
    }

    private static func slim(_ item: Item) -> Item {
        var it = item
        it.mediaSources = nil
        it.people = nil
        it.overview = nil
        return it
    }

    private func fetch(_ song: Item, attempt: Int) {
        guard let request = SongFile.request(song, attempt: attempt) else { return }
        let task = (background ? session : plain).downloadTask(with: request)
        task.taskDescription = [owner, song.id, String(attempt)].joined(separator: "|")
        task.resume()
    }

    /// Pictures and lyrics, so a saved song looks the same without a connection.
    private func extras(_ items: [Item]) {
        let folder = Self.folder(owner)
        Task {
            var done = Set<String>()
            for item in items {
                let art = folder.appending(path: Self.artName(item))
                if done.insert(art.path).inserted, !FileManager.default.fileExists(atPath: art.path), let url = Jellyfin.shared.picture(item, .poster, width: 800),
                   let (data, _) = try? await URLSession.shared.data(from: url), UIImage(data: data) != nil { try? data.write(to: art, options: .atomic) }
                if item.type == "Audio" {
                    let lines = await Jellyfin.shared.lyrics(item)
                    if !lines.isEmpty, let data = try? JSONEncoder().encode(lines) { try? data.write(to: folder.appending(path: Self.lyricsName(item.id)), options: .atomic) }
                }
            }
        }
    }

    /// Starts anything that was asked for but isn't on its way, such as after leaving home, where the server has another address.
    func carryOn() async {
        let mine = owner
        guard !shelf.waiting.isEmpty, Jellyfin.shared.ready else { return }
        let hosts = Set([Jellyfin.shared.base, Jellyfin.shared.host].compactMap { URL(string: $0)?.host() })
        var busy = Set<String>()
        for task in await allTasks() {
            guard let tag = Tag(task.taskDescription), tag.owner == mine else { continue }
            if hosts.contains(task.originalRequest?.url?.host() ?? "") { busy.insert(tag.song) } else { task.cancel() }
        }
        guard mine == owner else { return }
        for (id, w) in shelf.waiting where !busy.contains(id) { fetch(w.item, attempt: 0) }
    }

    func cancel() {
        let mine = owner
        shelf.waiting = [:]
        batch = 0
        tidyCollections()
        store()
        Task { for task in await allTasks() where Tag(task.taskDescription)?.owner == mine { task.cancel() } }
    }

    struct Tag {
        var owner: String, song: String, attempt: Int
        init?(_ text: String?) {
            let parts = (text ?? "").split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, let n = Int(parts[2]) else { return nil }
            (owner, song, attempt) = (parts[0], parts[1], n)
        }
    }

    fileprivate func refused(_ tag: Tag) async {
        background = false
        if tag.owner == owner, let waiting = shelf.waiting[tag.song] { fetch(waiting.item, attempt: tag.attempt) }
    }

    fileprivate func arrived(_ tag: Tag, _ file: URL?) async {
        // Usually the person using the app, but a long download can finish after someone else signed in.
        var theirs = tag.owner == owner ? shelf : Self.read(tag.owner)
        guard let waiting = theirs.waiting[tag.song] else { if let file, theirs.songs[tag.song] == nil { try? FileManager.default.removeItem(at: file) }; return }
        var good = false
        if let file { good = await SongFile.whole(file, waiting.item) }
        theirs = tag.owner == owner ? shelf : Self.read(tag.owner)
        guard theirs.waiting[tag.song] != nil else { if let file { try? FileManager.default.removeItem(at: file) }; return }
        if good, let file {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            theirs.waiting[tag.song] = nil
            theirs.songs[tag.song] = Song(item: waiting.item, file: file.lastPathComponent, bytes: Int64(size), when: .now, alone: waiting.alone)
        } else {
            if let file { try? FileManager.default.removeItem(at: file) }
            if tag.owner == owner, tag.attempt + 1 < SongFile.tries { fetch(waiting.item, attempt: tag.attempt + 1); return }
            theirs.waiting[tag.song] = nil
            if tag.owner == owner { failed += 1 }
        }
        if tag.owner == owner { shelf = theirs; tidyCollections(); store() } else { Self.write(theirs, tag.owner) }
    }

    // MARK: Removing

    func remove(_ song: Item) {
        drop([song.id])
        tidyCollections()
        store()
    }

    /// Songs saved on their own, or in another album or playlist, stay.
    func remove(_ collection: Collection) {
        shelf.collections.removeAll { $0.id == collection.id }
        let others = Set(shelf.collections.flatMap(\.songs))
        drop(collection.songs.filter { !others.contains($0) && shelf.songs[$0]?.alone != true })
        store()
    }

    private func drop(_ ids: [String]) {
        let folder = Self.folder(owner)
        for id in ids {
            guard let song = shelf.songs.removeValue(forKey: id) else { continue }
            try? FileManager.default.removeItem(at: folder.appending(path: song.file))
            try? FileManager.default.removeItem(at: folder.appending(path: Self.lyricsName(id)))
            let art = Self.artName(song.item)
            if !shelf.songs.values.contains(where: { Self.artName($0.item) == art }) { try? FileManager.default.removeItem(at: folder.appending(path: art)) }
        }
    }
    private func tidyCollections() {
        let known = Set(shelf.songs.keys).union(shelf.waiting.keys)
        shelf.collections.removeAll { known.isDisjoint(with: $0.songs) }
    }
    private func store() { Self.write(shelf, owner) }

    /// iOS opens the app for a moment when downloads finish while it is closed.
    func wake() async {
        open(Jellyfin.shared.me?.userId)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in courier.whenDone(done) }
    }
}

/// Hears about finished downloads, also when the app was closed.
private final class Courier: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<Void, Never>?
    private var work: [Task<Void, Never>] = []

    func whenDone(_ c: CheckedContinuation<Void, Never>) {
        let old = lock.withLock { defer { waiting = c }; return waiting }
        old?.resume()
    }

    private func tell(_ tag: Downloads.Tag, _ file: URL?) {
        let job = Task { @MainActor in await Downloads.shared.arrived(tag, file) }
        lock.withLock { work.append(job) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let tag = Downloads.Tag(downloadTask.taskDescription) else { return }
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200, let kind = SongFile.kind(location) else { return tell(tag, nil) }
        // iOS deletes the file as soon as this returns.
        let place = Downloads.folder(tag.owner).appending(path: SongFile.name(tag.song) + "." + kind)
        try? FileManager.default.removeItem(at: place)
        do { try FileManager.default.moveItem(at: location, to: place); tell(tag, place) } catch { tell(tag, nil) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error, (error as? URLError)?.code != .cancelled, let tag = Downloads.Tag(task.taskDescription) else { return }
        NSLog("Marquee: download failed: %@", String(describing: error))
        if (error as? URLError)?.code == .unknown, session.configuration.identifier != nil {
            let job = Task { @MainActor in await Downloads.shared.refused(tag) }
            lock.withLock { work.append(job) }
        } else { tell(tag, nil) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let (jobs, done) = lock.withLock { defer { work = []; waiting = nil }; return (work, waiting) }
        Task { for job in jobs { await job.value }; done?.resume() }
    }
}

// MARK: Screens

/// Everything saved on this phone. Works without a connection.
struct DownloadsView: View {
    @State private var saved = Downloads.shared

    var body: some View {
        let songs = saved.songs
        LazyVStack(alignment: .leading, spacing: 18) {
            if !saved.shelf.waiting.isEmpty {
                HStack {
                    ProgressView()
                    Text("Saving \(min(saved.batch, saved.batch - saved.shelf.waiting.count + 1)) of \(saved.batch)").font(.subheadline)
                    Spacer()
                    Button("Cancel") { saved.cancel() }.glassButton()
                }.padding(.horizontal, 18)
            }
            if saved.failed > 0 { Text(saved.failed == 1 ? "1 song couldn't be saved." : "\(saved.failed) songs couldn't be saved.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 18) }
            if songs.isEmpty {
                if saved.shelf.waiting.isEmpty {
                    ContentUnavailableView("Nothing downloaded", systemImage: "arrow.down.circle", description: Text("Open an album or playlist and tap the download button, or use ••• next to a song."))
                        .padding(.top, 40)
                }
            } else {
                HStack(spacing: 12) {
                    Button { MusicPlayer.shared.play(songs) } label: { Label("Play", systemImage: "play.fill").padding(.horizontal, 10).padding(.vertical, 4) }.glassButton(prominent: true)
                    Button { MusicPlayer.shared.play(songs, shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle").padding(.vertical, 4) }.glassButton()
                }.fontWeight(.semibold).padding(.horizontal, 18)
                Text("\(songs.count) songs · \(saved.bytes.formatted(.byteCount(style: .file)))").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18)
                let collections = saved.shelf.collections.filter { !saved.songs(in: $0).isEmpty }
                if !collections.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(collections) { c in
                                NavigationLink { SavedCollectionPage(collection: c) } label: { Card(item: c.item, shape: .square, width: 140) }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 18)
                    }
                }
                LazyVStack(spacing: 0) { ForEach(Array(songs.enumerated()), id: \.element.id) { n, s in SongRow(song: s) { MusicPlayer.shared.play(songs, at: n) } } }
            }
        }.padding(.vertical, 8)
    }
}

struct SavedCollectionPage: View {
    let collection: Downloads.Collection
    @State private var saved = Downloads.shared
    @State private var asking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        let songs = saved.songs(in: collection)
        ScrollView {
            VStack(spacing: 12) {
                Artwork(item: collection.item, kind: .poster, width: 800).frame(width: 230, height: 230).clipShape(.rect(cornerRadius: 18)).shadow(radius: 18, y: 8)
                Text(collection.item.title).font(.title2.bold()).multilineTextAlignment(.center)
                Text(songs.count == collection.songs.count ? "\(songs.count) songs on this phone" : "\(songs.count) of \(collection.songs.count) songs on this phone").font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button { MusicPlayer.shared.play(songs) } label: { Label("Play", systemImage: "play.fill").padding(.horizontal, 10).padding(.vertical, 4) }.glassButton(prominent: true)
                    Button { MusicPlayer.shared.play(songs, shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle").padding(.vertical, 4) }.glassButton()
                    Button { asking = true } label: { Image(systemName: "trash").padding(.vertical, 4) }.glassButton().accessibilityLabel("Remove download")
                }.fontWeight(.semibold).disabled(songs.isEmpty)
            }.padding(18)
            LazyVStack(spacing: 0) { ForEach(Array(songs.enumerated()), id: \.element.id) { n, s in SongRow(song: s, number: n + 1) { MusicPlayer.shared.play(songs, at: n) } } }
        }
        .background(LookBackdrop())
        .navigationBarTitleDisplayMode(.inline)
        .modifier(RemoveQuestion(collection: collection, asking: $asking) { dismiss() })
    }
}

struct RemoveQuestion: ViewModifier {
    let collection: Downloads.Collection?
    @Binding var asking: Bool
    var after: () -> Void = {}
    func body(content: Content) -> some View {
        content.confirmationDialog("Remove this download?", isPresented: $asking, titleVisibility: .visible) {
            Button("Remove from this phone", role: .destructive) { if let collection { Downloads.shared.remove(collection) }; after() }
        } message: { Text("Songs you saved on their own, or in another album or playlist, stay.") }
    }
}

/// The button on an album or playlist.
struct DownloadButton: View {
    let item: Item
    let songs: [Item]
    @State private var saved = Downloads.shared
    @State private var asking = false

    var body: some View {
        let mine = saved.collection(item.id), here = songs.allSatisfy(saved.has), busy = songs.contains(where: saved.isWaiting)
        Button { if mine != nil, here { asking = true } else if !busy { saved.save(songs, from: item) } } label: {
            Group { if busy { ProgressView() } else { Image(systemName: mine != nil && here ? "arrow.down.circle.fill" : "arrow.down.circle") } }.padding(.vertical, 4)
        }
        .glassButton()
        .accessibilityLabel(busy ? "Downloading" : mine != nil && here ? "Remove download" : "Download to this phone")
        .modifier(RemoveQuestion(collection: mine, asking: $asking))
    }
}

/// What opens when the server can't be reached but there is music on the phone.
struct OfflineView: View {
    let retry: () async -> Void
    @State private var music = MusicPlayer.shared
    @State private var playerOpen = false
    @Namespace private var space
    @State private var trying = false
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            ScrollView { DownloadsView() }
                .background(LookBackdrop())
                .navigationTitle("Downloaded")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { trying = true; Task { await retry(); trying = false } } label: { if trying { ProgressView() } else { Text("Reconnect") } }.disabled(trying)
                    }
                }
        }
        .safeAreaInset(edge: .bottom) {
            if music.song != nil { MiniPlayer(open: $playerOpen, space: space).frame(height: 56).glass(in: .rect(cornerRadius: 18)).padding(.horizontal, 12).padding(.bottom, 4) }
        }
        .sheet(isPresented: $playerOpen) { NowPlayingView().navigationTransition(.zoom(sourceID: "player", in: space)) }
    }
}
