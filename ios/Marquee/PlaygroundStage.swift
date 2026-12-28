import AVFoundation
import MetalKit
import SwiftUI

/// Opens Visuals and Sing along over everything, and Sound lab as a sheet.
struct StageDoor: ViewModifier {
    @Binding var show: Fun?
    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: .init(get: { show == .sound ? nil : show }, set: { show = $0 })) { StageView(singing: $0 == .sing) }
            .sheet(isPresented: .init(get: { show == .sound }, set: { if !$0 { show = nil } })) { SoundLabSheet() }
    }
}

enum Stage {
    /// Something to play when nothing is: songs you know, shuffled.
    @MainActor static func music() async -> Bool {
        let music = MusicPlayer.shared
        if music.song != nil { if !music.playing { music.resume() }; return true }
        let songs = await Quiz.pool(everything: false).shuffled()
        if songs.isEmpty { music.problem = "No music in your library yet."; return false }
        music.play(Array(songs.prefix(60)))
        return true
    }
}

struct StageView: View {
    let singing: Bool
    @State private var words: Bool
    @State private var pictures: Bool
    @State private var scene = Int.random(in: 0..<1000)
    @State private var controls = true
    @State private var touched = Date.now
    @State private var sheet = false
    @State private var hadQuiet = false
    @State private var music = MusicPlayer.shared
    @State private var lab = SoundLab.shared
    @Environment(\.dismiss) private var dismiss

    init(singing: Bool) {
        self.singing = singing
        _words = State(initialValue: singing)
        _pictures = State(initialValue: !singing)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if pictures { VisualsView(state: lab.state, scene: scene).ignoresSafeArea() }
            else if let song = music.song { Artwork(item: song, kind: .poster, width: 200).blur(radius: 60).overlay(.black.opacity(0.6)).ignoresSafeArea() }
            if words { WordsView(plain: !pictures).padding(.horizontal, 22).padding(.bottom, controls ? 150 : 0).allowsHitTesting(false) }
            Color.clear.contentShape(.rect).ignoresSafeArea()
                .onTapGesture { if controls, pictures { scene += 1 } else { withAnimation { controls = true } }; touched = .now }
                .accessibilityLabel("Visuals").accessibilityHint("Shows the controls, then changes the picture")
            if controls { hud.transition(.opacity) }
        }
        .environment(\.colorScheme, .dark).foregroundStyle(.white)
        .statusBarHidden(!controls).persistentSystemOverlays(controls ? .automatic : .hidden)
        .sheet(isPresented: $sheet) { SoundLabSheet() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            hadQuiet = lab.quietVocals
            lab.listen(true)
            if singing { lab.set(quietVocals: true) }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if !hadQuiet { lab.set(quietVocals: false) }
            lab.listen(false)
        }
        .onChange(of: music.song == nil) { if music.song == nil { dismiss() } }
        .task(id: touched) { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { withAnimation { controls = false } } }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(24)); if music.playing { scene += 1 } } }
    }

    private var hud: some View {
        VStack(spacing: 14) {
            HStack {
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 30, height: 30) }.glassButton().buttonBorderShape(.circle).accessibilityLabel("Close")
            }
            Spacer()
            if let song = music.song { Text("\(song.title)  \(Text(song.artistLine).foregroundStyle(.secondary))").font(.system(.headline)).lineLimit(1) }
            if lab.waiting { Text(lab.problem ?? "Getting this song ready…").font(.system(.caption)).foregroundStyle(.secondary) }
            HStack(spacing: 34) {
                Button { act { music.previous() } } label: { Image(systemName: "backward.fill") }.accessibilityLabel("Previous song")
                Button { act { music.toggle() } } label: { Image(systemName: music.playing ? "pause.fill" : "play.fill").font(.system(size: 34)).frame(width: 44) }.accessibilityLabel(music.playing ? "Pause" : "Play")
                Button { act { music.next() } } label: { Image(systemName: "forward.fill") }.accessibilityLabel("Next song")
            }.font(.system(size: 24)).buttonStyle(.plain)
            HStack(spacing: 8) {
                choice("Visuals", pictures) { pictures.toggle() }
                choice("Words", words) { words.toggle() }
                choice("Quiet vocals", lab.quietVocals) { lab.set(quietVocals: !lab.quietVocals) }
                Button("Sound") { act { sheet = true } }.glassButton()
            }.font(.system(.footnote, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(18)
        .background { LinearGradient(colors: [.clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false) }
    }
    private func act(_ body: () -> Void) { touched = .now; body() }
    private func choice(_ name: String, _ on: Bool, _ change: @escaping () -> Void) -> some View {
        Button(name) { act(change) }.glassButton(prominent: on).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Words

/// The line being sung, filling up as it goes, with the ones before and after it.
struct WordsView: View {
    let plain: Bool
    @State private var music = MusicPlayer.shared
    @State private var lines: [LyricLine]?
    /// The player only says where it is a few times a second, so count on from the last time it did.
    @State private var mark = (time: 0.0, at: Date.now)
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation(paused: !music.playing)) { now in
            let t = mark.time + (music.playing ? min(1, now.date.timeIntervalSince(mark.at)) * Double(music.rate) : 0) + 0.12
            VStack(spacing: 26) {
                if let lines, !lines.isEmpty { sung(lines, t) }
                else { side(lines == nil ? "Finding the words…" : "No timed words for this song. Try the next one.") }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).multilineTextAlignment(.center)
        }
        .shadow(color: .black.opacity(plain ? 0 : 0.9), radius: 8)
        .onChange(of: music.time, initial: true) { mark = (music.time, .now) }
        .task(id: music.song?.id) {
            lines = nil
            guard let song = music.song else { return }
            let found = await Jellyfin.shared.lyrics(song).filter { $0.start != nil }
            if !Task.isCancelled { lines = found }
        }
    }

    @ViewBuilder private func sung(_ l: [LyricLine], _ t: Double) -> some View {
        let i = l.lastIndex { $0.start! <= t } ?? -1, from = i < 0 ? 0 : l[i].start!, next = i + 1 < l.count ? l[i + 1].start! : nil
        let to = next ?? from + 6, text = i < 0 ? "" : l[i].text, takes = min(to - from, max(1.4, Double(text.count) * 0.085))
        // A long gap after a line: count the singer back in with dots.
        let gap = next != nil && (i < 0 ? to > 3 : t > from + takes + 1 && to - from - takes > 4)
        if !gap, i > 0 { side(l[i - 1].text) }
        if gap { current(String(repeating: "● ", count: min(4, max(1, Int((to - t).rounded(.up))))), 0) } else if i >= 0 { current(text, min(1, max(0, (t - from) / takes))) }
        if i + 1 < l.count { side(l[i + 1].text) }
    }
    private func side(_ text: String) -> some View { Text(text).font(.system(size: 22, weight: .bold, design: .rounded)).opacity(0.45) }
    private func current(_ text: String, _ done: Double) -> some View {
        // Letter by letter, so that a long line fills one row after the other.
        let sung = Int((Double(text.count) * done).rounded())
        return Text("\(Text(text.prefix(sung)).foregroundStyle(theme.accent))\(Text(text.dropFirst(sung)).foregroundStyle(.white))")
            .font(.system(size: 42, weight: .heavy, design: .rounded)).minimumScaleFactor(0.5)
    }
}

// MARK: Pictures

/// Pictures that feed on themselves: each frame is the last one, stretched, turned and faded, with the sound's wave drawn over it.
struct VisualsView: UIViewRepresentable {
    let state: SoundState
    let scene: Int

    func makeCoordinator() -> Painter { Painter(state) }
    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: context.coordinator.device)
        v.colorPixelFormat = .bgra8Unorm
        v.framebufferOnly = true
        v.preferredFramesPerSecond = 60
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        v.delegate = context.coordinator
        context.coordinator.show(scene, now: true)
        return v
    }
    func updateUIView(_ v: MTKView, context: Context) { context.coordinator.show(scene) }

    struct Look {
        /// zoom, turn, swirl, fade; line or ring, ring size, colour, mirrors; ripple size, ripple count, glow, colour spread
        var motion = SIMD4<Float>(), wave = SIMD4<Float>(), extra = SIMD4<Float>()
        init() {}
        init(_ scene: Int) {
            var dice = Dice(scene + 3)
            func r(_ range: ClosedRange<Float>) -> Float { .random(in: range, using: &dice) }
            motion = [r(0.965...1.018), r(-0.03...0.03), r(-0.09...0.09), r(0.945...0.975)]
            wave = [Bool.random(using: &dice) ? 0 : 1, r(0.12...0.3), r(0...1), [0, 0, 3, 4, 6].randomElement(using: &dice)!]
            extra = [r(0...0.012), r(3...11), r(0.0016...0.0034), r(0.1...0.9)]
        }
    }

    final class Painter: NSObject, MTKViewDelegate {
        let device = MTLCreateSystemDefaultDevice()
        private struct Numbers { var size = SIMD2<Float>(), time: Float = 0, loud: Float = 0, sound = SIMD4<Float>(), motion = SIMD4<Float>(), wave = SIMD4<Float>(), extra = SIMD4<Float>() }
        private let state: SoundState
        private var queue: MTLCommandQueue?, feed: MTLRenderPipelineState?, finish: MTLRenderPipelineState?
        private var pages: [MTLTexture] = []
        private var from = Look(), to = Look(), look = Look(), changed = 0.0, scene: Int?
        private let began = CACurrentMediaTime()
        private var usual = SIMD3<Float>(repeating: 0.05), smooth = SIMD3<Float>()

        init(_ state: SoundState) {
            self.state = state
            super.init()
            guard let device, let library = try? device.makeLibrary(source: Self.source, options: nil) else { return }
            queue = device.makeCommandQueue()
            func pipeline(_ name: String, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: "corner")
                d.fragmentFunction = library.makeFunction(name: name)
                d.colorAttachments[0].pixelFormat = format
                return try? device.makeRenderPipelineState(descriptor: d)
            }
            feed = pipeline("feed", .rgba16Float)
            finish = pipeline("show", .bgra8Unorm)
        }

        func show(_ n: Int, now: Bool = false) {
            guard n != scene else { return }
            scene = n
            from = look
            to = Look(n)
            changed = now ? -10 : CACurrentMediaTime()
            if now { look = to }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            // Half the screen's sharpness is plenty for something this soft.
            let k = min(1, 900 / max(size.width, size.height, 1))
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, Int(size.width * k)), height: max(1, Int(size.height * k)), mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            pages = (0..<2).compactMap { _ in device?.makeTexture(descriptor: d) }
            fresh = true
        }
        private var fresh = true

        func draw(in view: MTKView) {
            guard pages.count == 2, let queue, let feed, let finish, let screen = view.currentDrawable, let pass = view.currentRenderPassDescriptor, let buffer = queue.makeCommandBuffer() else { return }
            let now = CACurrentMediaTime(), mix = Float(min(1, max(0, (now - changed) / 2.5))), ease = mix * mix * (3 - 2 * mix)
            look.motion = from.motion + (to.motion - from.motion) * ease
            look.wave = from.wave + (to.wave - from.wave) * ease
            look.wave.w = ease < 0.5 ? from.wave.w : to.wave.w
            look.extra = from.extra + (to.extra - from.extra) * ease

            // Louder or quieter than this song usually is, so quiet songs move as much as loud ones.
            let raw = SIMD3(state.bass, state.middle, state.treble)
            usual += (raw - usual) * 0.004
            usual = simd_max(usual, SIMD3(repeating: 0.004))
            let lift = simd_min(raw / usual, SIMD3(repeating: 3))
            smooth += (lift - smooth) * 0.35
            let silent = raw.max() < 0.0005 // nothing to hear yet: drift gently
            var wave = silent ? (0..<256).map { sinf(Float($0) * 0.12 + Float(now) * 2) * 0.05 } : state.wave(256)
            let gain = silent ? 1 : 0.16 / max(0.02, usual.sum())
            for i in wave.indices { wave[i] = max(-1, min(1, wave[i] * gain)) }

            var n = Numbers(size: SIMD2(Float(pages[0].width), Float(pages[0].height)), time: Float(now - began), loud: silent ? 0.4 : smooth.sum() / 3,
                            sound: SIMD4(smooth.x, smooth.y, smooth.z, 0), motion: look.motion, wave: look.wave, extra: look.extra)
            let target = MTLRenderPassDescriptor()
            target.colorAttachments[0].texture = pages[1]
            target.colorAttachments[0].loadAction = .clear
            target.colorAttachments[0].storeAction = .store
            if fresh {
                // New pages hold leftovers from other pictures.
                let wipe = MTLRenderPassDescriptor()
                wipe.colorAttachments[0].texture = pages[0]
                wipe.colorAttachments[0].loadAction = .clear
                wipe.colorAttachments[0].storeAction = .store
                buffer.makeRenderCommandEncoder(descriptor: wipe)?.endEncoding()
                fresh = false
            }
            func paint(_ pass: MTLRenderPassDescriptor, _ how: MTLRenderPipelineState, _ picture: MTLTexture) {
                guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
                e.setRenderPipelineState(how)
                e.setFragmentTexture(picture, index: 0)
                e.setFragmentBytes(&n, length: MemoryLayout<Numbers>.stride, index: 0)
                e.setFragmentBytes(wave, length: wave.count * 4, index: 1)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            paint(target, feed, pages[0])
            paint(pass, finish, pages[1])
            buffer.present(screen)
            buffer.commit()
            pages.swapAt(0, 1)
        }

        /// Compiled on the phone, so building the app doesn't need Apple's separate Metal tools.
        private static let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct Numbers { float2 size; float time; float loud; float4 sound; float4 motion; float4 wave; float4 extra; };
        struct Spot { float4 at [[position]]; float2 uv; };
        vertex Spot corner(uint i [[vertex_id]]) {
            float2 p = float2((i << 1) & 2, i & 2);
            return { float4(p * 2 - 1, 0, 1), float2(p.x, 1 - p.y) };
        }
        static float3 hue(float h) { return clamp(abs(fract(h + float3(0, 2.0 / 3, 1.0 / 3)) * 6 - 3) - 1, 0.0, 1.0); }
        static float2 turned(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }
        static float heard(constant float *wave, float x) {
            float f = clamp(x, 0.0, 1.0) * 254; int i = int(f);
            return mix(wave[i], wave[i + 1], fract(f));
        }
        constexpr sampler soft(filter::linear, address::mirrored_repeat);

        fragment float4 feed(Spot in [[stage_in]], texture2d<float> last [[texture(0)]], constant Numbers &n [[buffer(0)]], constant float *wave [[buffer(1)]]) {
            float2 shape = n.size / min(n.size.x, n.size.y), p = (in.uv - 0.5) * shape;
            float r = length(p), bass = n.sound.x, treble = n.sound.z;
            float2 q = turned(p, n.motion.y * (0.5 + 0.5 * bass) + n.motion.z * exp(-r * 3));
            q *= n.motion.x - 0.006 * (bass - 1);
            q += n.extra.x * float2(sin(q.y * n.extra.y * 3 + n.time), cos(q.x * n.extra.y * 3 - n.time * 0.8));
            float3 c = max(last.sample(soft, q / shape + 0.5).rgb * n.motion.w - 0.0025, 0.0);

            float a = atan2(p.y, p.x);
            float ring = abs(r - (n.wave.y + 0.03 * bass + 0.2 * heard(wave, abs(a) / M_PI_F)));
            float2 l = turned(p, 0.4 * sin(n.time * 0.13));
            float line = abs(l.y - 0.3 * heard(wave, l.x / shape.x + 0.5));
            float d = mix(ring, line, n.wave.x);
            float3 ink = hue(n.wave.z + n.time * 0.02 + n.extra.w * r);
            c += ink * min(n.extra.z * (0.6 + 0.4 * n.loud) / (d + 0.003), 0.8);

            for (int i = 0; i < 3; i++) {
                float t = n.time * (0.31 + 0.11 * i) + i * 2.1;
                float2 s = 0.42 * float2(cos(t), sin(t * 1.3)) * shape * 0.8;
                c += hue(n.wave.z + 0.35 + i * 0.13 + n.time * 0.015) * min(0.00022 * treble / (dot(p - s, p - s) + 0.0004), 0.5);
            }
            return float4(min(c, 2.5), 1);
        }

        fragment float4 show(Spot in [[stage_in]], texture2d<float> page [[texture(0)]], constant Numbers &n [[buffer(0)]]) {
            float2 shape = n.size / min(n.size.x, n.size.y), p = (in.uv - 0.5) * shape;
            if (n.wave.w > 1) {
                float part = M_PI_F / n.wave.w, a = atan2(p.y, p.x) + n.time * 0.05;
                a = abs(fmod(a + 20 * M_PI_F, 2 * part) - part);
                p = length(p) * float2(cos(a), sin(a));
            }
            float3 c = page.sample(soft, p / shape + 0.5).rgb;
            c += 0.35 * page.sample(soft, p * 0.94 / shape + 0.5).gbr;
            c = 1 - exp(-c * 1.5);
            c *= 1 - 0.35 * smoothstep(0.4, 1.1, length((in.uv - 0.5) * 2) * 0.75);
            return float4(c, 1);
        }
        """
    }
}
