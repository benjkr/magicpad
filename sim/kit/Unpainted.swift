import AppKit

/// SwiftUI paints each of its layers on the graphics card, and the main thread waits for that. In checks, that took most of the time,
/// although hardly anyone looks. So layers only remember that they have to be painted, until somebody asks for a picture.
enum Unpainted {
    private static let layers = NSHashTable<CALayer>.weakObjects()
    private static var isPainting = false

    private static let name = NSSelectorFromString("display")

    static func install() {
                guard let type = NSClassFromString("RBLayer"), let method = class_getInstanceMethod(type, name) else {
            fputs("macOS paints in another way now, so checks are slower\n", stderr)
            return
        }
        typealias Display = @convention(c) (CALayer, Selector) -> Void
        let display = unsafeBitCast(method_getImplementation(method), to: Display.self)
        let later: @convention(block) (CALayer) -> Void = { layer in
            if isPainting { display(layer, name) } else { layers.add(layer) }
        }
        // Only for this class, also if it has the method from the one above it.
        class_replaceMethod(type, name, imp_implementationWithBlock(later), method_getTypeEncoding(method))
    }

    static func paint() {
        isPainting = true
        layers.allObjects.forEach { $0.setNeedsDisplay() }
        layers.removeAllObjects()
        CATransaction.flush()
        isPainting = false
    }
}
