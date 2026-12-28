import CoreText
import PhotosUI
import SwiftUI
import UIKit

// MARK: Fonts

/// Each look's own lettering. The text styles below stand in for Apple's across the app, so `.font(.title3)` anywhere
/// follows the look, still grows with the phone's text size, and stays the system font for plain Marquee.
enum LookFont {
    nonisolated(unsafe) private(set) static var look = ""
    private static let registered: Void = {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }()

    @MainActor static func use(_ name: String) {
        _ = registered
        guard name != look else { return }
        look = name
        let bar = UINavigationBar.appearance()
        func title(_ size: CGFloat) -> [NSAttributedString.Key: Any]? { face(heading: true).flatMap { UIFont(name: $0.name, size: size * $0.scale) }.map { [.font: $0] } }
        bar.largeTitleTextAttributes = title(34)
        bar.titleTextAttributes = title(17)
    }

    private static func face(heading: Bool) -> (name: String, scale: CGFloat)? {
        switch look {
        case "kuromi": ("UnifrakturCook-Bold", heading ? 1.08 : 1.2) // blackletter looks small next to other fonts
        case "baby": heading ? ("CherryBombOne-Regular", 1) : ("FredokaLight-Medium", 1.04)
        default: nil
        }
    }

    static func font(_ style: Font.TextStyle, _ size: CGFloat, heading: Bool = false) -> Font {
        guard let f = face(heading: heading) else { return .system(style, design: nil, weight: nil) }
        return .custom(f.name, size: size * f.scale, relativeTo: style)
    }
}

extension Font {
    static var largeTitle: Font { LookFont.font(.largeTitle, 34, heading: true) }
    static var title: Font { LookFont.font(.title, 28, heading: true) }
    static var title2: Font { LookFont.font(.title2, 22, heading: true) }
    static var title3: Font { LookFont.font(.title3, 20, heading: true) }
    static var headline: Font { LookFont.font(.headline, 17) }
    static var body: Font { LookFont.font(.body, 17) }
    static var callout: Font { LookFont.font(.callout, 16) }
    static var subheadline: Font { LookFont.font(.subheadline, 15) }
    static var footnote: Font { LookFont.font(.footnote, 13) }
    static var caption: Font { LookFont.font(.caption, 12) }
    static var caption2: Font { LookFont.font(.caption2, 11) }
}

// MARK: Pictures that belong to a look

/// The pictures for a look live on the owner's server and are fetched after signing in. None are in the app or its source.
@MainActor @Observable
final class LookArt {
    static let shared = LookArt()
    enum Slot: String, CaseIterable, Identifiable {
        case logo, hero, loader
        var id: String { rawValue }
        var title: String { self == .logo ? "Next to the name" : self == .hero ? "On the home billboard" : "While loading" }
    }

    private(set) var pictures: [Slot: UIImage] = [:]
    /// A cast of characters, for the looks that have one.
    private(set) var pals: [UIImage] = []
    @ObservationIgnored private var loaded = ""
    /// What is still to be fetched.
    @ObservationIgnored private var slots: [Slot] = []
    @ObservationIgnored private var names: [String] = []

    func load() async {
        let jf = Jellyfin.shared, look = jf.look, me = jf.me?.userId ?? ""
        let key = me + "|" + look.theme + "|" + (look.pals ?? []).joined(separator: ",")
        if key != loaded {
            loaded = key
            pictures = [:]
            pals = []
            slots = look.theme == "kuromi" ? Slot.allCases : []
            names = Array((look.pals ?? []).shuffled().prefix(12))
        }
        // This also runs again once the server has been found, for anything that couldn't be fetched before.
        guard !me.isEmpty else { return }
        for wait in [0, 2, 6, 20] where !(slots.isEmpty && names.isEmpty) {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            for slot in slots {
                let image = await fetch("/theme/" + slot.rawValue)
                guard loaded == key, !Task.isCancelled else { return }
                if let image { pictures[slot] = image; slots.removeAll { $0 == slot } }
            }
            for name in names {
                let image = await fetch("/theme/pal/" + name)
                guard loaded == key, !Task.isCancelled else { return }
                if let image { pals.append(image); names.removeAll { $0 == name } }
            }
        }
    }

    private func fetch(_ path: String) async -> UIImage? {
        guard let request = Jellyfin.shared.serviceRequest(path), let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 600, height: 600).fitting(UIImage(data: data)?.size))
    }

    func pal(_ n: Int) -> UIImage? { pals.isEmpty ? nil : pals[abs(n) % pals.count] }

    func save(_ image: UIImage, as slot: Slot) async throws {
        var side = 900.0, data: Data?
        while side > 200 { // the server takes less than 1 MB at a time
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: side, height: side).fitting(image.size)
            data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            if data!.count < 900_000 { break }
            side *= 0.75
        }
        guard let data, data.count < 900_000, var request = Jellyfin.shared.serviceRequest("/theme/" + slot.rawValue, method: "PUT", timeout: 60) else { throw Problem("That picture is too big.") }
        request.setValue("image/png", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (_, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("The server didn't save that picture. Only the owner can change them.") }
        loaded = ""
        await load()
    }
}

extension CGSize {
    /// The largest size with the picture's shape that fits in this one, never bigger than the picture.
    func fitting(_ picture: CGSize?) -> CGSize {
        guard let p = picture, p.width > 0, p.height > 0 else { return self }
        let k = min(1, width / p.width, height / p.height)
        return CGSize(width: p.width * k, height: p.height * k)
    }
}

// MARK: Small drawn pieces

extension View {
    /// The edge of a poster or picture: rounder with a white frame in the pink look, and capped with snow at Christmas.
    func lookFrame(corner: CGFloat, seed: Int) -> some View { modifier(LookFrame(corner: corner, seed: seed)) }
}

private struct LookFrame: ViewModifier {
    let corner: CGFloat, seed: Int
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.name == "baby" ? 20 : corner)
        content.clipShape(shape)
            .overlay { if theme.name == "baby" { shape.strokeBorder(.white, lineWidth: 4) } }
            .overlay(alignment: .top) { if let winter = theme.winter { SnowCap(seed: seed).fill(winter.snow).frame(height: 13).clipShape(shape).shadow(color: .black.opacity(0.3), radius: 1.5, y: 1.5) } }
            .shadow(color: theme.name == "baby" ? theme.accent.opacity(0.22) : .clear, radius: 7, y: 5)
    }
}

struct Heart: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        var path = Path()
        path.move(to: p(0.5, 1))
        path.addCurve(to: p(0, 0.32), control1: p(0.32, 0.82), control2: p(0, 0.6))
        path.addCurve(to: p(0.5, 0.2), control1: p(0, -0.06), control2: p(0.4, -0.1))
        path.addCurve(to: p(1, 0.32), control1: p(0.6, -0.1), control2: p(1, -0.06))
        path.addCurve(to: p(0.5, 1), control1: p(1, 0.6), control2: p(0.68, 0.82))
        return path
    }
}

/// What every page sits on.
struct LookBackdrop: View {
    @Environment(\.theme) private var theme
    var body: some View {
        ZStack {
            theme.background
            if theme.name == "baby" { Image(uiImage: Self.wallpaper).resizable(resizingMode: .tile) }
        }.ignoresSafeArea().accessibilityHidden(true)
    }

    /// Pale hearts, clouds and stars, 220 points square.
    private static let wallpaper = UIGraphicsImageRenderer(size: CGSize(width: 220, height: 220)).image { c in
        let g = c.cgContext
        g.setFillColor(UIColor(red: 1, green: 0.83, blue: 0.894, alpha: 1).cgColor)
        g.addPath(Heart().path(in: CGRect(x: 26, y: 28, width: 28, height: 25)).cgPath)
        g.fillEllipse(in: CGRect(x: 172, y: 26, width: 8, height: 8))
        g.fillPath()
        g.setFillColor(UIColor(red: 0.804, green: 0.918, blue: 0.984, alpha: 1).cgColor)
        for e in [CGRect(x: 123, y: 91, width: 14, height: 14), CGRect(x: 134, y: 83, width: 24, height: 22), CGRect(x: 153, y: 87, width: 18, height: 18), CGRect(x: 130, y: 94, width: 34, height: 11), CGRect(x: 66, y: 116, width: 7, height: 7)] { g.fillEllipse(in: e) }
        g.setFillColor(UIColor(red: 1, green: 0.941, blue: 0.722, alpha: 1).cgColor)
        g.addPath(Star().path(in: CGRect(x: 52, y: 167, width: 25, height: 25)).cgPath)
        g.fillPath()
        g.fillEllipse(in: CGRect(x: 186, y: 172, width: 8, height: 8))
    }
}

struct Star: Shape {
    func path(in r: CGRect) -> Path {
        Path { path in
            for i in 0..<10 {
                let a = Double(i) * .pi / 5 - .pi / 2, d = i % 2 == 0 ? 0.5 : 0.23
                let p = CGPoint(x: r.midX + r.width * d * cos(a), y: r.midY + r.height * d * sin(a))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
        }
    }
}

/// The name at the top of Home, with the look's own picture beside it.
struct Wordmark: View {
    @Environment(\.theme) private var theme
    @State private var art = LookArt.shared
    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let logo = art.pictures[.logo] { Image(uiImage: logo).resizable().scaledToFit().frame(width: 40, height: 40) }
                else {
                    Group { if theme.name.isEmpty { RoundedRectangle(cornerRadius: 8).frame(width: 28, height: 28) } else { Heart().frame(width: 30, height: 27) } }
                        .foregroundStyle(theme.accent.gradient)
                        .overlay { Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(.white) }
                }
            }
            .overlay(alignment: .top) { if theme.winter != nil { SantaHat().frame(width: 25, height: 19).rotationEffect(.degrees(14)).offset(x: 8, y: -11) } }
            Text("Marquee").font(.title2.weight(.heavy)).fixedSize()
        }
        .shadow(color: theme.light ? .clear : .black.opacity(0.5), radius: 6)
        .accessibilityElement(children: .ignore).accessibilityLabel("Marquee").accessibilityAddTraits(.isHeader)
    }
}

/// Lets the picture at the top of a page run into the page. On a light look the clock above it is black, so the top is paler too.
struct Fade: View {
    @Environment(\.theme) private var theme
    var body: some View {
        LinearGradient(colors: [theme.background.opacity(0), theme.background], startPoint: .center, endPoint: .bottom)
        if theme.light { LinearGradient(colors: [theme.background.opacity(0.85), theme.background.opacity(0)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.4)) }
    }
}

/// The wordmark, without the glass bubble iOS 26 puts around toolbar buttons.
struct WordmarkBar: ViewModifier {
    func body(content: Content) -> some View {
        content.toolbar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) { Wordmark() }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { Wordmark() }
            }
        }
    }
}

/// Shown while a whole page loads.
struct Loading: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var art = LookArt.shared
    @State private var up = false
    var body: some View {
        Group {
            if let picture = art.pictures[.loader] ?? art.pal(0) {
                Image(uiImage: picture).resizable().scaledToFit().frame(width: 110, height: 110).offset(y: up ? -14 : 0)
            } else if !theme.name.isEmpty {
                Heart().fill(theme.accent).frame(width: 46, height: 42).scaleEffect(up ? 1.18 : 0.95)
            } else { ProgressView().controlSize(.large) }
        }
        .animation(still ? nil : .easeInOut(duration: 0.55).repeatForever(), value: up)
        .onAppear { up = !still }
        .frame(maxWidth: .infinity)
        .accessibilityElement().accessibilityLabel("Loading")
    }
}

/// The picture that stands on the billboard: the look's own one, or the characters taking turns.
struct BillboardPal: View {
    let turn: Int
    @State private var art = LookArt.shared
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        if let picture = art.pal(turn) ?? art.pictures[.hero] {
            Image(uiImage: picture).resizable().scaledToFit().frame(width: 128, height: 128)
                .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                .offset(y: here || still ? 0 : 40).opacity(here || still ? 1 : 0)
                .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.45)) { here = true } }
                .accessibilityHidden(true)
        }
    }
}

/// The whole cast, at the end of Home.
struct Parade: View {
    @State private var art = LookArt.shared
    var body: some View {
        if !art.pals.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 14)], spacing: 14) {
                ForEach(Array(art.pals.enumerated()), id: \.offset) { Image(uiImage: $1).resizable().scaledToFit().frame(height: 66) }
            }.padding(.horizontal, 24).padding(.top, 20).accessibilityHidden(true)
        }
    }
}

/// A row's name, with a character peeking over it in the looks that have some.
struct RowTitle: View {
    let title: String
    var more: Extra?
    @State private var art = LookArt.shared
    var body: some View {
        HStack(spacing: 6) {
            if let more {
                NavigationLink(value: more) { HStack(spacing: 5) { name; Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary) } }.buttonStyle(.plain)
            } else { name }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottomTrailing) {
            let n = title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
            if let pal = art.pal(n) { Image(uiImage: pal).resizable().scaledToFit().frame(width: 58, height: 58).offset(x: n % 2 == 0 ? 0 : -64, y: 12).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .padding(.horizontal, 18)
    }
    private var name: some View { Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader) }
}

// MARK: Settings

struct LookSettings: View {
    @AppStorage("winter") private var winter = "auto"
    @State private var art = LookArt.shared
    @State private var picking = LookArt.Slot.logo
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    @State private var problem: String?
    @State private var saving: LookArt.Slot?
    private let jf = Jellyfin.shared

    var body: some View {
        Section {
            Picker("Christmas look", selection: $winter) { Text("Automatic").tag("auto"); Text("On").tag("on"); Text("Off").tag("off") }
                .photosPicker(isPresented: $choosing, selection: $photo, matching: .images)
                .onChange(of: photo) { save() }
                .alert("Sorry", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
            if jf.look.theme == "kuromi" {
                ForEach(LookArt.Slot.allCases) { slot in
                    Button { picking = slot; choosing = true } label: {
                        HStack {
                            Text(slot.title)
                            Spacer()
                            if saving == slot { ProgressView() }
                            else if let p = art.pictures[slot] { Image(uiImage: p).resizable().scaledToFit().frame(width: 38, height: 38) }
                            else { Image(systemName: "photo.badge.plus").foregroundStyle(.tint) }
                        }
                    }.foregroundStyle(.primary).accessibilityHint("Choose a picture")
                }
            }
        } header: { Text("Look") } footer: { Text("Your colours, lettering and pictures come with your login. Automatic shows the Christmas look from 1 December to 6 January.") }
    }

    private func save() {
        guard let photo else { return }
        let slot = picking
        saving = slot
        Task {
            do {
                guard let data = try await photo.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw Problem("Couldn't open that picture.") }
                try await art.save(image, as: slot)
            } catch { problem = error.localizedDescription }
            saving = nil
            self.photo = nil
        }
    }
}
