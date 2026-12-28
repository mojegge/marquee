import SwiftUI

private struct SpotifyCover: View {
    let image: String?
    var body: some View {
        Color.secondary.opacity(0.1).aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: image.flatMap { URL(string: $0) }) { phase in
                    if let cover = phase.image { cover.resizable().scaledToFill() }
                    else { Image(systemName: "music.note.list").font(.largeTitle).foregroundStyle(.secondary) }
                }
            }
            .clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
    }
}

struct SpotifyShelf: View {
    @State private var saved: [SpotifySummary] = []
    @State private var failed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("From Spotify").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            NavigationLink { SpotifyImportView() } label: {
                Label("Import playlist or album", systemImage: "plus.circle.fill")
            }.glassButton(prominent: true)
            if failed { LoadProblem(text: "Couldn’t load saved imports.") { Task { await load() } } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 14, alignment: .top)], spacing: 18) {
                ForEach(saved) { entry in
                    NavigationLink {
                        SpotifyImportView(savedID: entry.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            SpotifyCover(image: entry.image)
                            Text(entry.name).font(.headline).lineLimit(2)
                            Text("\(entry.count) tracks").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                }
            }
            Divider()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        .task(id: Jellyfin.shared.me?.userId) { saved = []; await load() }
    }

    private func load() async {
        do {
            let entries = try await Jellyfin.shared.spotifyImports()
            try Task.checkCancellation()
            saved = entries
            failed = false
        } catch { if !Task.isCancelled { failed = true } }
    }
}

struct SpotifyImportView: View {
    var savedID: String? = nil
    var link: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var input = ""
    @State private var request = ""
    @State private var wide = false
    @State private var result: SpotifyList?
    @State private var saved = false
    @State private var busy = false
    @State private var message = ""
    @State private var confirmRemoval = false
    @State private var queued: Set<String> = []
    private let jf = Jellyfin.shared

    var body: some View {
        Group {
            if link != nil { content }
            else {
                ScrollView { content.padding(.vertical) }
                    .navigationTitle(savedID == nil ? "Import from Spotify" : "From Spotify")
                    .navigationBarTitleDisplayMode(.inline)
                    .background(LookBackdrop())
            }
        }
        .task(id: request) { await load() }
        .alert("Remove this saved import?", isPresented: $confirmRemoval) {
            Button("Remove", role: .destructive) {
                guard let result else { return }
                Task {
                    busy = true
                    defer { busy = false }
                    do { try await jf.removeImport(result.id); dismiss() }
                    catch { message = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The Jellyfin playlist and your music will stay.") }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            if savedID == nil && link == nil {
                Text("Paste a public Spotify playlist or album link. Marquee checks your library first, then looks online for the rest.").foregroundStyle(.secondary)
                TextField("Spotify link", text: $input)
                    .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder).submitLabel(.go).onSubmit(start)
                Button("Import", action: start).glassButton(prominent: true).disabled(busy || input.isEmpty)
            }
            // A link pasted in Search sits in a lazy list, which never starts loading a view that has nothing to draw.
            if busy || link != nil && result == nil && message.isEmpty { ProgressView(result == nil ? "Finding songs…" : "Updating…") }
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(.secondary)
                if result == nil && !busy && (savedID != nil || link != nil) {
                    Button("Try again") { Task { await load() } }.glassButton()
                }
            }
            if let result {
                if wide && !typeSize.isAccessibilitySize {
                    HStack(alignment: .top, spacing: 28) {
                        details(result).frame(width: 260)
                        tracks(result).frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(spacing: 20) { details(result); tracks(result) }
                }
            }
        }
        .frame(maxWidth: 1000, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 680 } action: { wide = $0 }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
    }

    private func details(_ list: SpotifyList) -> some View {
        let songs = jf.allowed(list.songs)
        let online = songs.compactMap(\.online)
        let pending = Set(online.map(\.videoId)).subtracting(queued)
        return VStack(alignment: .leading, spacing: 12) {
            SpotifyCover(image: list.image).frame(maxWidth: 220).frame(maxWidth: .infinity)
            Text(list.name).font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text("\(songs.count - online.count) in library · \(online.count) online").foregroundStyle(.secondary)
            if list.hidden > 0 { Text("\(list.hidden) hidden by your explicit music setting.") }
            if list.maybeMore == true { Text("Spotify may only share the first 100 tracks.").font(.footnote) }
            if !songs.isEmpty {
                HStack {
                    Button { MusicPlayer.shared.play(songs) } label: { Label("Play", systemImage: "play.fill") }.glassButton(prominent: true)
                    Button { MusicPlayer.shared.play(songs, shuffle: true) } label: { Image(systemName: "shuffle") }.glassButton().accessibilityLabel("Shuffle")
                }
            }
            Group {
                if saved && savedID != nil {
                    Button("Remove from Marquee", role: .destructive) { confirmRemoval = true }
                } else if saved {
                    Label("Saved in Playlists", systemImage: "checkmark.circle")
                } else if !list.tracks.isEmpty {
                    Button("Save as playlist") { Task { await save(list) } }.glassButton()
                }
                if !pending.isEmpty {
                    Button("Add \(pending.count) to NAS") { Task { await add(online) } }.glassButton()
                }
            }.disabled(busy)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tracks(_ list: SpotifyList) -> some View {
        let songs = jf.allowed(list.songs)
        return LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(songs.indices, id: \.self) { i in
                SongRow(song: songs[i]) { MusicPlayer.shared.play(songs, at: i) }.padding(.horizontal, -18) // the row brings its own margins
            }
            if !list.missing.isEmpty {
                Text("Not found").font(.headline).padding(.top)
                ForEach(list.missing.indices, id: \.self) { i in
                    Text(list.missing[i].title).font(.body.bold())
                    Text((list.missing[i].artists ?? []).joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func start() {
        guard !busy else { return }
        guard SpotifyList.accepts(input) else {
            message = "Use a public Spotify playlist or album link."
            return
        }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if request == value { Task { await load() } }
        else { request = value }
    }

    private func load() async {
        guard savedID != nil || link != nil || !request.isEmpty else { return }
        busy = true
        message = ""
        saved = false
        result = nil
        defer { busy = false }
        do {
            var url = (link ?? request).trimmingCharacters(in: .whitespacesAndNewlines)
            if let savedID {
                let cached = try await jf.spotifyList(saved: savedID)
                try Task.checkCancellation()
                result = cached
                saved = true
                guard let original = cached.url, SpotifyList.accepts(original) else { return }
                url = original
            }
            var fresh = try await jf.spotifyList(link: url)
            try Task.checkCancellation()
            guard savedID == nil || fresh.id == savedID else { throw Problem("The Spotify link changed.") }
            fresh.jf = result?.jf
            if savedID == nil {
                let entries = try await jf.spotifyImports()
                if entries.contains(where: { $0.id == fresh.id }) {
                    fresh.jf = try await jf.spotifyList(saved: fresh.id).jf
                }
            }
            try Task.checkCancellation()
            result = fresh
            if saved { await save(fresh) }
        } catch {
            if !Task.isCancelled {
                message = saved ? "Showing the saved version. Couldn’t refresh it." : error.localizedDescription
            }
        }
    }

    private func save(_ list: SpotifyList) async {
        busy = true
        defer { busy = false }
        do {
            let synced = try await jf.saveImport(list)
            saved = true
            message = synced ? "" : "Saved in Marquee. Reopen to retry Jellyfin sync."
        } catch { message = error.localizedDescription }
    }

    private func add(_ songs: [OnlineSong]) async {
        busy = true
        defer { busy = false }
        let owner = jf.me
        var seen = queued
        var failures = 0
        var submitted = 0
        for song in songs where seen.insert(song.videoId).inserted {
            guard !Task.isCancelled, owner == jf.me else { return }
            do {
                try await jf.addToLibrary(song)
                queued.insert(song.videoId)
                submitted += 1
            } catch { failures += 1 }
            message = "\(submitted) queued for NAS · \(failures) failed"
        }
    }
}
