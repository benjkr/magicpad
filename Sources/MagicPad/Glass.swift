import AppKit
import SwiftUI

// Glass shows and bends whatever is behind it on the screen, also other apps' windows, as long as
// its own window is transparent. macOS only draws clear glass in the active window and frosts it
// everywhere else, so these windows always say they look active. Should a macOS update rename
// the property, the glass is frosted again and nothing else changes.

class GlassWindow: NSWindow {
    @objc(hasKeyAppearance) var looksActive: Bool { true }
}

final class GlassPanel: NSPanel {
    @objc(hasKeyAppearance) var looksActive: Bool { true }
}

/// Liquid Glass on macOS 26 and later, and the closest earlier look before that.
extension View {
    /// Bends what is behind it.
    @ViewBuilder
    func glass(in shape: some Shape, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            glassEffect(.clear.tint(tint), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
        #else
        background(.ultraThinMaterial, in: shape)
        #endif
    }

    /// Glass for text and controls, like in Control Center: the thin material blurs what is behind
    /// it, so they are readable on anything.
    func panelGlass(in shape: some Shape) -> some View {
        modifier(PanelGlass(shape: shape))
    }

    @ViewBuilder
    func glassButton(isProminent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if isProminent {
                buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large)
            } else {
                buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
            }
        } else {
            controlSize(.large)
        }
        #else
        controlSize(.large)
        #endif
    }
}

private struct PanelGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .glass(in: shape, tint: colorScheme == .dark ? .black.opacity(0.2) : .white.opacity(0.3))
            .background(.ultraThinMaterial, in: shape)
    }
}

extension View {
    /// Draws it once into a picture, until it changes. Otherwise every blur, shadow, mask and gradient in it is calculated again for each
    /// picture on the screen in which something moves above, below or next to it. `edge` is how far it reaches past its frame, which
    /// would be cut off. Not for glass, which has to see what is behind it.
    func drawnOnce(edge: CGFloat = 0) -> some View {
        padding(edge).drawingGroup().padding(-edge)
    }
}

/// The light that catches the top and bottom edge of a piece of glass, like in Control Center.
struct GlassRim<S: InsettableShape>: View {
    let shape: S
    var strength = 1.0

    var body: some View {
        shape
            .strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.55 * strength), location: 0),
                        .init(color: .white.opacity(0.12), location: 0.3),
                        .init(color: .white.opacity(0.12), location: 0.7),
                        .init(color: .white.opacity(0.45 * strength), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
            // Keeps the edge visible on white.
            .background(shape.stroke(.black.opacity(0.3), lineWidth: 1))
            .allowsHitTesting(false)
    }
}

/// Apple's own buttons turn gray or faint while another app is the active one, which is the usual
/// case for a menu bar app.
struct BubbleButton: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .foregroundStyle(isProminent ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(isProminent ? Color.blue : Color.primary.opacity(0.14), in: Capsule())
            .overlay(GlassRim(shape: Capsule()))
            .brightness(configuration.isPressed ? -0.15 : 0)
            .contentShape(Capsule())
            .fixedSize()
    }
}
