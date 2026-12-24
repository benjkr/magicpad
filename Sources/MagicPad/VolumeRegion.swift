import SwiftUI

/// The volume area on the trackpad.
struct VolumeRegion: View {
    let model: TrackpadModel
    let look: Live<PadItem.Look>
    let size: CGSize
    let scale: CGFloat

    var body: some View {
        Plate(look: look, size: size, scale: scale) { LevelFill(model: model, level: model.level) }
    }
}

/// How much of the plate is filled during a slide.
private struct LevelFill: View {
    @ObservedObject var model: TrackpadModel
    @ObservedObject var level: Live<Double?>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { space in
            if let level = level.value {
                Rectangle().fill(model.fillColor(colorScheme)).frame(width: space.size.width * level)
            }
        }
    }
}
