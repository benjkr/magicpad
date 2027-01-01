import MagicPadCore
import SwiftUI

/// Record Performance, in the settings under General: starts a recording, shows that it is going on, and hands it over.
struct RecorderCard: View {
    private let recorder = PerformanceRecorder.shared
    @ObservedObject private var state = PerformanceRecorder.shared.state

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: state.value == .recording ? "record.circle.fill" : "gauge.with.dots.needle.bottom.50percent")
                .font(.system(size: 22))
                .foregroundStyle(state.value == .recording ? Color.red : Color.primary)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Record Performance").font(.headline)
                detail.font(.callout).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .fixedSize()
            Spacer(minLength: 0)
            if state.value == .recording { LoadGraph() }
            HStack(spacing: 8) { buttons }
        }
        .frame(height: 40)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(width: 904)
        .settingsCard()
    }

    @ViewBuilder
    private var detail: some View {
        switch state.value {
        case .idle: Text("Makes a file that shows your agent what takes power.")
        case .recording: RecordingTime()
        case .finishing: Text("Getting it ready…")
        case .done: Text("Copy the file in the Finder, and paste it into a new thread.")
        case .failed: Text("The file couldn't be saved.")
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch state.value {
        case .idle, .failed: Button("Record", action: recorder.start).buttonStyle(BubbleButton(isProminent: true))
        case .recording: Button("Stop", action: recorder.stop).buttonStyle(BubbleButton(isProminent: true))
        case .finishing: ProgressView().controlSize(.small)
        case .done:
            Button("Record Again", action: recorder.start).buttonStyle(BubbleButton())
            Button("Show in Finder", action: recorder.showFile).buttonStyle(BubbleButton(isProminent: true))
        }
    }
}

private struct RecordingTime: View {
    @ObservedObject private var seconds = PerformanceRecorder.shared.seconds

    var body: some View {
        Text("\(seconds.value / 60):\(String(format: "%02d", seconds.value % 60))").monospacedDigit() + Text("  Use MagicPad, then click its icon in the menu bar.")
    }
}

/// How busy the graphics processor is with MagicPad, as it is recorded.
private struct LoadGraph: View {
    @ObservedObject private var loads = PerformanceRecorder.shared.loads
    private static let size = CGSize(width: CGFloat(PerformanceRecorder.shownLoads) * 4 - 1, height: 30)

    var body: some View {
        HStack(spacing: 10) {
            Canvas { context, size in
                for place in 0..<PerformanceRecorder.shownLoads {
                    let index = loads.value.count - PerformanceRecorder.shownLoads + place
                    let load = index >= 0 ? loads.value[index] : 0
                    // The square root, so that little can be told apart as well.
                    let height = max(2, size.height * load.squareRoot())
                    let bar = CGRect(x: CGFloat(place) * 4, y: size.height - height, width: 3, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(.primary.opacity(index >= 0 ? 0.8 : 0.2)))
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            Text("GPU \(loads.value.last.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")")
                .font(.callout)
                .monospacedDigit()
                .frame(width: 66, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
