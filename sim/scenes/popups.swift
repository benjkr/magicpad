import AppKit
import MagicPadCore

/// The popup, with and without a notch: a slide of the volume, a pause, play, and the next song.
@MainActor
private func popup(_ sim: Sim, hasNotch: Bool, isLate: Bool = false) {
    let notch = CGSize(width: 190, height: 32)
    // Only for this scene, because the others run at the same time.
    UserDefaults.standard.setVolatileDomain(
        hasNotch ? ["notch": [Double(notch.width), Double(notch.height)]] : [:], forName: UserDefaults.argumentDomain)
    sim.region = CGRect(x: hasNotch ? 640 : 1280, y: 0, width: 640, height: 360)
    sim.scale = 2
    sim.length = 7.4
    // The camera is in front of everything.
    let cutout = CALayer()
    cutout.frame = CGRect(x: 960 - notch.width / 2, y: 1080 - notch.height, width: notch.width, height: notch.height)
    cutout.backgroundColor = .black
    cutout.cornerRadius = 9
    cutout.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    cutout.zPosition = 8_000
    if hasNotch { sim.stage.addSublayer(cutout) }

    let overlay = Overlay()
    overlay.warmUp()
    sim.at(0.9) { overlay.prepare() }
    var level = 0.25
    sim.eachFrame { time in
        guard (1.0...2.3).contains(time) else { return }
        let part = (time - 1) / 1.3, smooth = part * part * (3 - 2 * part)
        level = 0.25 + 0.5 * smooth
        overlay.show(.level(.volume, level))
    }
    sim.at(1.7) { sim.still("slide") }
    sim.at(2.7) { overlay.show(.playback(isPlaying: false, volume: level)) }
    sim.at(3.0) { sim.still("pause") }
    sim.at(3.6) { overlay.show(.playback(isPlaying: true, volume: level)) }
    sim.at(4.5) {
        overlay.show(.skip(.next))
        overlay.hide()
    }
    sim.at(4.65) {
        NowPlaying.shared.isLate = isLate
        NowPlaying.shared.number = 1
    }
    sim.at(5.15) { NowPlaying.shared.isLate = false }
    sim.at(5.4) { sim.still("next") }
    _ = overlay
}

let scenes: [String: @MainActor (Sim) -> Void] = [
    "notch": { popup($0, hasNotch: true) }, "corner": { popup($0, hasNotch: false) },
    // The cover arrives after the song.
    "late": { popup($0, hasNotch: true, isLate: true) }, "latecorner": { popup($0, hasNotch: false, isLate: true) },
]
