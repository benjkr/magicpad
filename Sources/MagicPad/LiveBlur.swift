import AppKit
import SwiftUI

/// Softly blurs whatever is behind the window. Apple's materials blur so much that no shapes are
/// left, and their strength can't be set. This uses the layer they are made of, which is private.
/// Without it, this is the thinnest material. Changes of the radius are animated.
struct LiveBlur: View {
    let radius: Double

    var body: some View {
        if BlurView.isAvailable {
            BlurLayer(radius: radius)
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }
}

private struct BlurLayer: NSViewRepresentable {
    let radius: Double

    func makeNSView(context: Context) -> BlurView { BlurView() }
    func updateNSView(_ view: BlurView, context: Context) { view.radius = radius }
}

final class BlurView: NSView {
    private static let layerType = NSClassFromString("CABackdropLayer") as? CALayer.Type
    private static let filterType = NSClassFromString("CAFilter") as? NSObject.Type
    private static let makeFilter = NSSelectorFromString("filterWithType:")
    static let isAvailable = layerType != nil && filterType?.responds(to: makeFilter) == true

    /// Only blurs. Its size is that of the view.
    let backdrop: CALayer

    var radius = 0.0 {
        didSet {
            guard radius != oldValue else { return }
            let key = "filters.blur.inputRadius"
            let current = backdrop.presentation()?.value(forKeyPath: key) ?? oldValue
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            backdrop.setValue(radius, forKeyPath: key)
            CATransaction.commit()
            guard window != nil else { return }
            // Done by the system, so it stays smooth whatever MagicPad is doing.
            let change = CABasicAnimation(keyPath: key)
            change.fromValue = current
            change.toValue = radius
            change.duration = 0.35
            change.timingFunction = CAMediaTimingFunction(name: .easeOut)
            backdrop.add(change, forKey: "radius")
        }
    }

    /// More `saturation` than 1 makes the colors stronger, like in Apple's materials.
    init(radius: Double = 0, saturation: Double = 1) {
        self.radius = radius
        backdrop = Self.layerType?.init() ?? CALayer()
        super.init(frame: .zero)
        wantsLayer = true
        guard let filter = Self.filterType?.perform(Self.makeFilter, with: "gaussianBlur")?
            .takeUnretainedValue() as? NSObject
        else { return }
        filter.setValue("blur", forKey: "name")
        filter.setValue(radius, forKey: "inputRadius")
        // Otherwise the edges fade out.
        filter.setValue(true, forKey: "inputNormalizeEdges")
        var filters = [filter]
        if saturation != 1,
           let color = Self.filterType?.perform(Self.makeFilter, with: "colorSaturate")?.takeUnretainedValue() as? NSObject {
            color.setValue(saturation, forKey: "inputAmount")
            filters.append(color)
        }
        backdrop.filters = filters
        backdrop.setValue(true, forKey: "windowServerAware")
        // Half the resolution is enough for something blurred, and a quarter if it is blurred a lot.
        backdrop.setValue(radius > 20 ? 0.25 : 0.5, forKey: "scale")
        // Not the view's own layer, because AppKit removes the filters from that.
        layer?.addSublayer(backdrop)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
