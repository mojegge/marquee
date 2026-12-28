import SwiftUI

// Movement shared by the pages. With Reduce Motion on, nothing here moves.

/// A tapped card: the page it opens grows out of the card's picture, and shrinks back into it.
struct Opened: Hashable { let item: Item; let source: UUID }

extension EnvironmentValues { @Entry var zoom: Namespace.ID? }

struct ZoomSource: ViewModifier {
    let id: UUID?
    @Environment(\.zoom) private var space
    func body(content: Content) -> some View {
        if let id, let space { content.matchedTransitionSource(id: id, in: space) } else { content }
    }
}

/// Cards give a little under the finger.
struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? 0.94 : 1).opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(duration: 0.35, bounce: 0.45), value: configuration.isPressed)
    }
}

/// The big picture at the top of a page: stretches when pulled down, and moves slower than the page when scrolled away.
struct Stretch: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content.visualEffect { [still] picture, place in
            let y = still ? 0 : place.frame(in: .scrollView).minY
            return picture.scaleEffect(y > 0 ? 1 + y / max(place.size.height, 1) : 1, anchor: .bottom).offset(y: y < 0 ? -y * 0.35 : 0)
        }
    }
}

struct PlayIcon: View {
    let playing: Bool
    var body: some View {
        Image(systemName: playing ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace)).animation(.snappy, value: playing)
    }
}

/// The colours of the cover, slowly turning behind the player. Blurred once while small, so that it costs little to move.
struct CoverGlow: View {
    let song: Item
    @State private var turned = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Color.black.overlay {
            ZStack {
                Artwork(item: song, kind: .poster, width: 200).frame(width: 90, height: 90).blur(radius: 7).padding(20).drawingGroup()
                    .id(song.id).transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.9), value: song.id)
            .scaleEffect(15).rotationEffect(.degrees(turned ? 360 : 0))
        }
        .overlay(.black.opacity(0.5)).clipped().accessibilityHidden(true)
        .onAppear { if !still { withAnimation(.linear(duration: 70).repeatForever(autoreverses: false)) { turned = true } } }
    }
}
