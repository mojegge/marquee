import AVKit
import SwiftUI

/// Over the film, under Apple's controls: who came, who paused, and who is still loading.
struct PartyNotes: View {
    @State private var party = Together.shared

    var body: some View {
        let slow = party.room.map { r in r.st.wait ? r.people.filter { $0.waiting && !$0.me }.map(\.name) : [] } ?? []
        ZStack {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(party.notes) { Text($0.text).font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.6), in: .capsule).transition(.opacity) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.leading, 18)
            if !slow.isEmpty {
                Text("Waiting for \(slow.joined(separator: ", "))…").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 10).background(.black.opacity(0.65), in: .capsule).offset(y: 70)
            }
        }
        .foregroundStyle(.white)
        .animation(.default, value: party.notes.map(\.id))
        .allowsHitTesting(false)
    }
}

/// Reactions, over everything else.
struct PartyReactions: View {
    @State private var party = Together.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { box in
            ForEach(party.floats) { Rising(float: $0, height: box.size.height, still: still).position(x: box.size.width * (1 - $0.x), y: box.size.height * 0.8) }
        }.foregroundStyle(.white).allowsHitTesting(false)
    }

    private struct Rising: View {
        let float: Together.Bubble, height: CGFloat, still: Bool
        @State private var up = false
        var body: some View {
            VStack(spacing: 2) {
                Text(float.emoji).font(.system(size: 44))
                Text(float.name).font(.caption.weight(.semibold)).shadow(radius: 3)
            }
            .fixedSize()
            .offset(y: up && !still ? -height * 0.55 : 0).opacity(up ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 3.4)) { up = true } }
        }
    }
}

/// The button over the film, and what it opens.
struct PartyBar: View {
    @State private var party = Together.shared
    @State private var video = VideoPlayer.shared
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        VStack(spacing: 8) {
            Button {
                if party.room != nil { withAnimation { party.panel.toggle() } } else if let film = video.film { party.begin(film) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.2.fill")
                    if party.entering { ProgressView().controlSize(.small) } else if let n = party.room?.people.count { Text("\(n)").monospacedDigit() }
                }.font(.subheadline.weight(.semibold)).frame(minWidth: 30, minHeight: 30)
            }
            .glassButton()
            .accessibilityLabel(party.room == nil ? "Watch together" : "Watching together, \(party.room?.people.count ?? 1) here")
            if party.panel, let room = party.room { panel(room).transition(.opacity) }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .opacity(party.barShown || party.panel ? 1 : 0)
        .animation(.easeInOut(duration: 0.25), value: party.barShown)
        .padding(.top, height == .compact ? 6 : 62)
    }

    private func panel(_ room: PartyRoom) -> some View {
        VStack(spacing: height == .compact ? 8 : 12) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Room code").font(.caption).foregroundStyle(.secondary)
                    Text(room.code).font(.system(.title, design: .monospaced, weight: .bold)).textSelection(.enabled)
                }
                Spacer()
                if let link = party.link { ShareLink(item: link, message: Text("Watch \(room.item.title) with me")) { Label("Invite", systemImage: "square.and.arrow.up") }.glassButton() }
            }
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(room.people) { p in
                        HStack {
                            Text(p.name + (p.me ? " (you)" : "")).fontWeight(.semibold).lineLimit(1)
                            Spacer()
                            Text(place(p)).foregroundStyle(.secondary)
                        }.font(.subheadline)
                    }
                }
            }.frame(height: min(CGFloat(room.people.count) * 27, height == .compact ? 54 : 135)).scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 0) {
                ForEach(Together.emoji, id: \.self) { e in
                    Button { party.react(e) } label: { Text(e).font(.title2).frame(maxWidth: .infinity, minHeight: 40).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("React \(e)")
                }
            }
            Button("Leave the room", role: .destructive) { party.leave() }.glassButton().font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .frame(width: 330)
        .background(.black.opacity(0.45), in: .rect(cornerRadius: 24))
        .glass(in: .rect(cornerRadius: 24))
    }

    private func place(_ p: PartyRoom.Person) -> String {
        if p.waiting { return "loading" }
        guard let gap = p.me ? party.gap : p.gap else { return "" }
        let ms = "\(Int((abs(gap) * 1000).rounded())) ms"
        return abs(gap) < 0.05 ? "in sync" : ms + (gap > 0 ? " ahead" : " behind")
    }

    /// Puts both layers on Apple's player.
    static func dress(_ c: AVPlayerViewController) {
        func add(_ host: UIViewController, to view: UIView) {
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            c.addChild(host)
            view.addSubview(host.view)
            host.didMove(toParent: c)
        }
        func cover(_ host: UIViewController, _ view: UIView) {
            add(host, to: view)
            host.view.isUserInteractionEnabled = false
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        }
        if let overlay = c.contentOverlayView { cover(UIHostingController(rootView: PartyNotes()), overlay) }
        let bar = UIHostingController(rootView: PartyBar())
        bar.sizingOptions = .intrinsicContentSize
        bar.safeAreaRegions = []
        add(bar, to: c.view)
        NSLayoutConstraint.activate([bar.view.centerXAnchor.constraint(equalTo: c.view.centerXAnchor), bar.view.topAnchor.constraint(equalTo: c.view.safeAreaLayoutGuide.topAnchor)])
        cover(UIHostingController(rootView: PartyReactions()), c.view)
        Together.shared.bar = bar.view
        Together.shared.poke()
    }
}

/// Someone else is watching something: join them?
struct InviteBanner: View {
    @State private var party = Together.shared
    @State private var music = MusicPlayer.shared

    var body: some View {
        Group {
            if let r = party.invite {
                HStack(spacing: 12) {
                    RoomPicture(id: r.item.id, width: 120).frame(width: 38, height: 56).clipShape(.rect(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.item.title).font(.subheadline.weight(.semibold))
                        Text("\(OpenRoom.names(r)) watching now").font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Join") { party.join(r.code) }.fontWeight(.semibold).glassButton(prominent: true)
                    Button { withAnimation { party.dismiss(r) } } label: { Image(systemName: "xmark").font(.footnote.bold()).frame(width: 30, height: 40).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel("Hide this invite")
                }
                .padding(10)
                .glass(in: .rect(cornerRadius: 20))
                .frame(maxWidth: 520)
                .padding(.horizontal, 14)
                .padding(.bottom, music.song == nil ? 62 : 124) // clear of the tabs and the small player
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }.animation(.spring(duration: 0.4), value: party.invite)
    }
}

extension OpenRoom {
    static func names(_ r: OpenRoom) -> String { r.people.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ") }
}

/// The room only says which title it is, so the picture is asked for without knowing more about it.
private struct RoomPicture: View {
    let id: String, width: Int
    @State private var image: UIImage?
    @Environment(\.theme) private var theme
    var body: some View {
        theme.panel.overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }.clipped().accessibilityHidden(true)
            .task(id: id) {
                image = nil
                if let url = URL(string: "\(Jellyfin.shared.base)/Items/\(id)/Images/Primary?fillWidth=\(width)&quality=85") { image = await Pictures.load(url) }
            }
    }
}

/// Opens or joins a room for a title.
struct TogetherButton: View {
    let item: Item
    var choice = VideoPlayer.Choice()
    @State private var party = Together.shared
    var body: some View {
        Button { party.begin(item, choice: choice) } label: {
            HStack(spacing: 7) {
                if party.entering { ProgressView().controlSize(.small) } else { Image(systemName: "person.2.fill") }
                Text(party.room == nil && party.openRoom(item.id) != nil ? "Join" : "Watch together").fontWeight(.semibold)
            }.padding(.horizontal, 6).padding(.vertical, 4)
        }.glassButton().disabled(party.entering)
    }
}

/// Open rooms, and a box for the code on someone else's screen.
struct TogetherPage: View {
    @State private var party = Together.shared
    @State private var code = ""
    @Environment(\.theme) private var theme

    /// Takes a code, or the whole link someone sent.
    private var clean: String? {
        let last = code.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/").last.map { $0.uppercased() } ?? ""
        return last.range(of: "^[A-Z0-9]{4}$", options: .regularExpression) != nil ? last : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Everyone's film stays on the same moment, here and on the website. To start, open a film or show and press Watch together.").foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    TextField("Room code or link", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().submitLabel(.join).onSubmit(join)
                        .padding(.horizontal, 14).frame(minHeight: 46).background(theme.panel, in: .rect(cornerRadius: 14))
                    Button(action: join) { Text("Join").fontWeight(.semibold).padding(.horizontal, 6).padding(.vertical, 5) }.glassButton(prominent: true).disabled(clean == nil || party.entering)
                }
                if !party.rooms.isEmpty {
                    Text("Open now").font(.title3.bold())
                    ForEach(party.rooms, id: \.code) { r in
                        HStack(spacing: 12) {
                            RoomPicture(id: r.item.id, width: 160).frame(width: 52, height: 78).clipShape(.rect(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(r.item.title).font(.headline).lineLimit(2)
                                if !r.item.sub.isEmpty { Text(r.item.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                Text(OpenRoom.names(r)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button("Join") { party.join(r.code) }.glassButton().disabled(party.entering || party.room?.code == r.code)
                        }
                    }
                }
            }.padding(18)
        }.navigationTitle("Watch together").navigationBarTitleDisplayMode(.inline)
            .onAppear { party.listing = true }.onDisappear { party.listing = false }
    }

    private func join() { if let clean { party.join(clean) } }
}
