import MagicPadCore
import SwiftUI

/// The song area on the trackpad.
struct SongRegion: View {
    let model: TrackpadModel
    let look: Live<PadItem.Look>
    let size: CGSize
    let scale: CGFloat

    var body: some View {
        Plate(look: look, size: size, scale: scale) { SkipGlow(model: model, skip: model.skip) }
    }
}

/// Lights up the side that was swiped to, until the finger lifts.
private struct SkipGlow: View {
    @ObservedObject var model: TrackpadModel
    @ObservedObject var skip: Live<Skip?>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            glow(from: .leading, to: .trailing).opacity(skip.value == .next ? 1 : 0)
            glow(from: .trailing, to: .leading).opacity(skip.value == .previous ? 1 : 0)
        }
        .animation(.easeOut(duration: skip.value == nil ? 0.3 : 0.12), value: skip.value)
    }

    private func glow(from start: UnitPoint, to end: UnitPoint) -> some View {
        let color = model.fillColor(colorScheme)
        return LinearGradient(colors: [color.opacity(0), color], startPoint: start, endPoint: end)
    }
}

/// The symbol of the song area: next in front of previous, as one icon.
struct PreviousAndNext: View {
    let unit: CGFloat

    var body: some View {
        ZStack {
            // Dimmed, so that the two don't blend together.
            arrows("backward.fill").offset(x: -0.28 * unit, y: -0.28 * unit).opacity(0.7)
            // Next, moved a little in every direction, cuts a gap that is equally wide everywhere.
            ForEach(0..<16, id: \.self) { step in
                let angle = Double(step) / 16 * 2 * .pi
                next.offset(x: cos(angle) * 0.12 * unit, y: sin(angle) * 0.12 * unit)
            }
            .blendMode(.destinationOut)
            next
        }
        // The offsets reach outside the frame, which would cut them off.
        .padding(unit)
        .compositingGroup()
        .padding(-unit)
    }

    private var next: some View { arrows("forward.fill").offset(x: 0.28 * unit, y: 0.28 * unit) }

    private func arrows(_ name: String) -> some View {
        Image(systemName: name).resizable().scaledToFit().frame(width: 1.2 * unit)
    }
}
