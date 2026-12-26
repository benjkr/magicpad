import MagicPadCore
import SwiftUI

/// A control on the trackpad, and what lights up in it.
struct ControlRegion: View {
    let model: TrackpadModel
    let item: ControlItem
    let look: Live<ControlItem.Look>
    let size: CGSize
    let scale: CGFloat

    var body: some View {
        Plate(look: look, size: size, scale: scale) {
            switch item.kind.gesture {
            case .slide: LevelFill(model: model, look: look, level: item.level, scale: scale)
            case .swipe: SkipGlow(model: model, look: look, skip: item.skip)
            case .choose, .list: ChoiceGlow(model: model, look: look, choice: item.choice, scale: scale)
            case .press: PressGlow(model: model, isPressed: item.isPressed)
            }
        }
    }
}

/// How much of the plate is filled during a slide.
private struct LevelFill: View {
    @ObservedObject var model: TrackpadModel
    @ObservedObject var look: Live<ControlItem.Look>
    @ObservedObject var level: Live<Double?>
    let scale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { space in
            if let level = level.value {
                let isAcross = look.value.area.axis == .across
                let level = knob(at: level, in: space.size, isAcross)
                Rectangle().fill(model.fillColor(colorScheme))
                    .frame(
                        width: space.size.width * (isAcross ? level : 1),
                        height: space.size.height * (isAcross ? 1 : level))
                    .frame(width: space.size.width, height: space.size.height, alignment: .bottomLeading)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: level.value == nil ? 0.3 : 0.12), value: level.value == nil)
    }

    /// Where the knob is, as a part of the plate, so that the light ends there.
    private func knob(at level: Double, in size: CGSize, _ isAcross: Bool) -> Double {
        let length = isAcross ? size.width : size.height
        let track = SliderTrack(
            isAcross: isAcross, length: length, side: isAcross ? size.height : size.width, scale: scale)
        return 0.5 + track.place(of: level) / length
    }
}

/// Lights up the side that was swiped to, until the finger lifts.
private struct SkipGlow: View {
    @ObservedObject var model: TrackpadModel
    @ObservedObject var look: Live<ControlItem.Look>
    @ObservedObject var skip: Live<Skip?>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isAcross = look.value.area.axis == .across
        let low = isAcross ? UnitPoint.leading : .bottom, high = isAcross ? UnitPoint.trailing : .top
        ZStack {
            glow(from: low, to: high).opacity(skip.value == .next ? 1 : 0)
            glow(from: high, to: low).opacity(skip.value == .previous ? 1 : 0)
        }
        .animation(.easeOut(duration: skip.value == nil ? 0.3 : 0.12), value: skip.value)
    }

    private func glow(from start: UnitPoint, to end: UnitPoint) -> some View {
        let color = model.fillColor(colorScheme)
        return LinearGradient(colors: [color.opacity(0), color], startPoint: start, endPoint: end)
    }
}

/// Lights up the part of the plate that stands for what is chosen.
private struct ChoiceGlow: View {
    @ObservedObject var model: TrackpadModel
    @ObservedObject var look: Live<ControlItem.Look>
    @ObservedObject var choice: Live<Choice?>
    let scale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { space in
            if let choice = choice.value {
                let isAcross = look.value.area.axis == .across
                let length = isAcross ? space.size.width : space.size.height
                let track = SliderTrack(
                    isAcross: isAcross, length: length, side: isAcross ? space.size.height : space.size.width, scale: scale)
                let light = track.light(of: choice.count)
                let place = length / 2 + track.place(ofPart: choice.index, of: choice.count)
                Rectangle().fill(model.fillColor(colorScheme))
                    .frame(width: isAcross ? light : space.size.width, height: isAcross ? space.size.height : light)
                    .position(x: isAcross ? place : space.size.width / 2, y: isAcross ? space.size.height / 2 : space.size.height - place)
                    .transition(.opacity)
            }
        }
        // Together with the knob.
        .animation(choice.value == nil ? .easeOut(duration: 0.3) : .spring(response: 0.25, dampingFraction: 0.8), value: choice.value)
    }
}

/// Lights up while a finger is on a button.
private struct PressGlow: View {
    @ObservedObject var model: TrackpadModel
    @ObservedObject var isPressed: Live<Bool>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle().fill(model.fillColor(colorScheme))
            .opacity(isPressed.value ? 1 : 0)
            .animation(.easeOut(duration: isPressed.value ? 0.06 : 0.35), value: isPressed.value)
    }
}
