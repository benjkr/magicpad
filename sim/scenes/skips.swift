import AppKit
import MagicPadCore

/// How the arrows sprint when songs are skipped: next, two quick ones, and previous.
@MainActor
private func skips(_ sim: Sim, hasNotch: Bool = true, title: String? = nil, hasSong: Bool = true, pause: Double = 0.3) {
    UserDefaults.standard.setVolatileDomain(hasNotch ? ["notch": [190.0, 32.0]] : [:], forName: UserDefaults.argumentDomain)
    sim.region = CGRect(x: 760, y: 0, width: 400, height: 225)
    sim.scale = 4
    // Counts what is filmed, so slow motion needs more.
    sim.length = 6 * sim.slow
    if hasNotch { sim.drawNotch(CGSize(width: 190, height: 32)) }
    NowPlaying.shared.title = title
    NowPlaying.shared.number = hasSong ? 10 : nil
    let overlay = Overlay()
    overlay.warmUp()
    sim.at(0.6) { overlay.prepare() }
    for (time, skip) in [(0.8, Skip.next), (2.1, .next), (2.1 + pause, .next), (3.8, .previous)] {
        sim.at(time) { overlay.show(.skip(skip)) }
        sim.at(time + 0.12) { if hasSong { NowPlaying.shared.number! += skip == .next ? 1 : -1 } }
    }
    sim.at(4.0) { overlay.hide() }
    _ = overlay
}

let scenes: [String: @MainActor (Sim) -> Void] = [
    "skips": { skips($0) }, "long": { skips($0, title: "A Song With a Name That Never Seems to End") },
    "plain": { skips($0, hasNotch: false) }, "unknown": { skips($0, hasSong: false) },
    // The second one while the arrows are still on their way out, and right when they come back in.
    "hasty": { skips($0, pause: 0.15) }, "early": { skips($0, pause: 0.283) },
]
