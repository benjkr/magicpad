import MagicPadCore
import SwiftUI

/// What a control looks like as a symbol.
extension ControlKind {
    enum Symbol {
        /// One of Apple's symbols, by name.
        case system(String)
        case previousAndNext
    }

    var symbol: Symbol {
        switch self {
        case .volume: return .system("speaker.wave.3.fill")
        case .brightness: return .system("sun.max.fill")
        case .keyboardLight: return .system("light.max")
        case .microphone: return .system("mic.fill")
        case .nightShift: return .system("sunset.fill")
        case .position: return .system("slider.horizontal.below.rectangle")
        case .songs: return .previousAndNext
        case .apps: return .system("square.on.square")
        case .queue: return .system("music.note.list")
        case .soundOutput: return .system("hifispeaker.fill")
        case .playPause: return .system("playpause.fill")
        case .mute: return .system("speaker.slash.fill")
        case .muteMicrophone: return .system("mic.slash.fill")
        case .darkMode: return .system("circle.lefthalf.filled")
        case .keepAwake: return .system("cup.and.saucer.fill")
        case .lockScreen: return .system("lock.fill")
        case .displayOff: return .system("moon.zzz.fill")
        case .missionControl: return .system("rectangle.3.group.fill")
        case .showDesktop: return .system("menubar.dock.rectangle")
        case .screenshot: return .system("camera.viewfinder")
        }
    }

    /// For the popup during a slide.
    func symbol(level: Double) -> (name: String, amount: Double) {
        switch self {
        case .volume:
            let waves = (level * 3).rounded(.up)
            return (waves == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", waves / 3)
        case .microphone: return (level == 0 ? "mic.slash.fill" : "mic.fill", 1)
        case .brightness: return (level < 0.5 ? "sun.min.fill" : "sun.max.fill", 1)
        case .keyboardLight: return (level < 0.5 ? "light.min" : "light.max", 1)
        default:
            if case .system(let name) = symbol { return (name, 1) }
            return ("circle", 1)
        }
    }

    /// What the popup says when a slider can't do anything.
    var missing: Readout {
        switch self {
        case .brightness: return Readout(symbol: "sun.min.fill", text: "No Brightness Control")
        case .keyboardLight: return Readout(symbol: "keyboard", text: "No Keyboard Light")
        case .microphone: return Readout(symbol: "mic.slash.fill", text: "No Input Level")
        case .nightShift: return Readout(symbol: "sunset.fill", text: "No Night Shift")
        case .apps: return Readout(symbol: "macwindow", text: "No Other Apps")
        case .position: return Readout(symbol: "play.slash.fill", text: "Nothing to Scrub")
        default: return Readout(symbol: "speaker.slash.fill", text: "No Volume Control")
        }
    }
}

struct ControlSymbol: View {
    let kind: ControlKind
    let height: CGFloat
    /// For a slider that shows its level.
    var level: Double?

    var body: some View {
        switch kind.symbol {
        case .system(let name):
            let (name, amount) = level.map(kind.symbol(level:)) ?? (name, 1)
            Image(systemName: name, variableValue: amount).modifier(SymbolSize(height: height))
        case .previousAndNext: PreviousAndNext(unit: height)
        }
    }
}

/// Lets a symbol grow along with what it is on. A font by itself would jump to its new size.
private struct SymbolSize: ViewModifier, Animatable {
    var height: CGFloat

    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View { content.font(.system(size: height, weight: .medium)) }
}

/// The symbol of the song control: next in front of previous, as one icon.
private struct PreviousAndNext: View {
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
