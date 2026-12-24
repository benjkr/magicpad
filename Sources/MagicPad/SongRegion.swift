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
