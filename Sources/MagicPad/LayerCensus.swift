import AppKit
import MagicPadCore

/// Says what is expensive to draw in MagicPad's windows: glass and blur, which draw what is behind them again for every picture, masks,
/// shadows, and animations that never end. Without any text that is on the screen.
@MainActor
enum LayerCensus {
    /// How many pieces of blur are listed one by one for each window.
    private static let most = 12

    static func lines() -> [String] {
        NSApp.windows.filter(\.isVisible).flatMap(lines(for:))
    }

    private struct Count {
        var layers = 0, hidden = 0, masks = 0, shadows = 0, groups = 0, shapes = 0
        /// The size on the screen and what it does, for each piece.
        var blurs: [(size: CGSize, text: String)] = []
        var animations: [String: Int] = [:]
    }

    private static func lines(for window: NSWindow) -> [String] {
        guard let view = window.contentView, let layer = (view.superview ?? view).layer ?? view.layer else { return [] }
        var count = Count()
        visit(layer, window.contentView?.layer ?? layer, 1, &count)
        let size = window.frame.size, scale = window.backingScaleFactor
        // The type of its content says which one it is. In SwiftUI, that is very long.
        let name = String(describing: type(of: view)).prefix { $0 != "<" }
        // The icon in the menu bar is always there.
        guard !name.hasPrefix("NSStatusBar") else { return [] }
        var lines = [
            "- Window with \(name), \(text(size)) points at \(Int(scale))x, \(window.isOpaque ? "opaque" : "see-through")"
                + (window.hasShadow ? ", with a shadow" : "") + (window.alphaValue < 1 ? ", opacity \(String(format: "%.2f", window.alphaValue))" : "")
                + (window.occlusionState.contains(.visible) ? "" : ", covered by others"),
            "  - \(count.layers) layers (\(count.hidden) more can't be seen), \(count.masks) masks, \(count.shadows) shadows, \(count.shapes) shapes, "
                + "\(count.groups) groups with opacity",
        ]
        if !count.blurs.isEmpty {
            let area = count.blurs.reduce(0) { $0 + $1.size.width * $1.size.height }
            lines.append("  - \(count.blurs.count) pieces of glass or blur, together \(Int((area / max(size.width * size.height, 1) * 100).rounded()))% of the window:")
            for (blur, number) in grouped(count.blurs).prefix(most) { lines.append("    - \(number)x \(blur)") }
        }
        if !count.animations.isEmpty {
            lines.append("  - Animations: " + count.animations.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(most).map { "\($0.value)x \($0.key)" }.joined(separator: ", "))
        }
        return lines
    }

    private static func grouped(_ blurs: [(size: CGSize, text: String)]) -> [(String, Int)] {
        var order: [String] = [], number: [String: Int] = [:]
        for blur in blurs.sorted(by: { $0.size.width * $0.size.height > $1.size.width * $1.size.height }) {
            let line = "\(text(blur.size)) \(blur.text)"
            if number[line] == nil { order.append(line) }
            number[line, default: 0] += 1
        }
        return order.map { ($0, number[$0] ?? 0) }
    }

    private static func text(_ size: CGSize) -> String { "\(Int(size.width.rounded()))×\(Int(size.height.rounded()))" }

    private static func visit(_ layer: CALayer, _ root: CALayer, _ opacity: Float, _ count: inout Count) {
        // Where it is just now, in an animation.
        let now = layer.presentation() ?? layer, opacity = opacity * now.opacity
        guard !layer.isHidden, opacity > 0.001 else {
            count.hidden += 1
            return
        }
        count.layers += 1
        if layer.mask != nil { count.masks += 1 }
        if layer.shadowOpacity > 0 { count.shadows += 1 }
        if layer is CAShapeLayer { count.shapes += 1 }
        if now.opacity < 1, layer.allowsGroupOpacity, (layer.sublayers?.count ?? 0) > 1 { count.groups += 1 }
        let kind = String(describing: type(of: layer)), filters = (layer.filters ?? []) + (layer.backgroundFilters ?? [])
        if kind.contains("Backdrop") || !filters.isEmpty {
            let size = layer.convert(layer.bounds, to: root).size
            count.blurs.append((CGSize(width: abs(size.width), height: abs(size.height)), describe(layer, kind, filters)))
        }
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key) else { continue }
            let path = (animation as? CAPropertyAnimation)?.keyPath ?? String(describing: type(of: animation))
            // `Stage` keeps its animations to hold what they ended with. Only what still moves costs anything.
            let end = animation.beginTime + animation.duration / Double(max(animation.speed, 0.001))
            let isEndless = animation.repeatCount == .infinity || animation.repeatDuration == .infinity
            guard isEndless || animation.beginTime == 0 || layer.convertTime(CACurrentMediaTime(), from: nil) < end else { continue }
            count.animations[path + (isEndless ? " " + PerformanceReport.endless : ""), default: 0] += 1
        }
        if let mask = layer.mask { visit(mask, root, opacity, &count) }
        for child in layer.sublayers ?? [] { visit(child, root, opacity, &count) }
    }

    private static func describe(_ layer: CALayer, _ kind: String, _ filters: [Any]) -> String {
        let names = filters.map { filter -> String in
            // Any other kind could end MagicPad when it is asked for something it doesn't know.
            guard let filter = filter as? NSObject, String(describing: type(of: filter)) == "CAFilter" else { return "filter" }
            let type = filter.value(forKey: "type") as? String
            let radius = type?.lowercased().contains("blur") == true ? filter.value(forKey: "inputRadius") as? Double : nil
            return (type ?? "filter") + (radius.map { " \(String(format: "%.0f", $0))" } ?? "")
        }
        let scale = kind.contains("Backdrop") ? (layer.value(forKey: "scale") as? Double).map { String(format: ", at %.2f of the resolution", $0) } : nil
        return kind + (names.isEmpty ? "" : " (\(names.joined(separator: ", ")))") + (scale ?? "")
    }
}
