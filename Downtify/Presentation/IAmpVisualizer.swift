import SwiftUI

/// iAmp spectrum analyzer and oscilloscope, drawn from `PlaybackSpectrumMonitor`.
/// Tapping cycles analyzer → oscilloscope → off, as on the classic player. Off and Reduce Motion draw nothing
/// moving and stop the audio feed. Decorative, so hidden from VoiceOver.
struct IAmpVisualizer: View {
    enum Mode: String { case spectrum, oscilloscope, off }

    @EnvironmentObject private var monitor: PlaybackSpectrumMonitor
    @Environment(\.downtifyPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("iamp.visualizer.mode") private var mode = Mode.spectrum
    @State private var subscribed = false

    private var active: Bool { mode != .off && !reduceMotion && scenePhase == .active }

    var body: some View {
        Canvas { context, size in
            switch mode {
            case .spectrum: drawSpectrum(context, size)
            case .oscilloscope: drawScope(context, size)
            case .off: break
            }
        }
        .background(palette.iAmpDisplay)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !reduceMotion else { return }
            mode = mode.next
        }
        .onAppear { update() }
        .onDisappear { setSubscribed(false) }
        .onChange(of: active) { update() }
        .accessibilityHidden(true)
    }

    private func update() { setSubscribed(active) }

    private func setSubscribed(_ on: Bool) {
        guard on != subscribed else { return }
        subscribed = on
        if on { monitor.subscribe() } else { monitor.unsubscribe() }
    }

    private func drawSpectrum(_ context: GraphicsContext, _ size: CGSize) {
        let bands = monitor.bands, peaks = monitor.peaks
        guard !bands.isEmpty else { return }
        let gap: CGFloat = 1
        let width = max(1, (size.width - gap * CGFloat(bands.count - 1)) / CGFloat(bands.count))
        let gradient = palette.iAmpLevelGradient
        let shading = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero,
                                                             endPoint: CGPoint(x: 0, y: size.height))
        for index in bands.indices {
            let x = CGFloat(index) * (width + gap)
            // A dim floor line, so a silent analyzer still reads as a display.
            context.fill(Path(CGRect(x: x, y: size.height - 1, width: width, height: 1)),
                         with: .color(palette.iAmpDisplayDim))
            let height = CGFloat(bands[index]) * size.height
            if height >= 1 {
                context.fill(Path(CGRect(x: x, y: size.height - height, width: width, height: height)), with: shading)
            }
            let peakY = size.height - CGFloat(peaks[index]) * size.height
            if peaks[index] > 0 {
                context.fill(Path(CGRect(x: x, y: max(0, peakY - 1), width: width, height: 1)),
                             with: .color(palette.iAmpSpectrumPeak))
            }
        }
    }

    private func drawScope(_ context: GraphicsContext, _ size: CGSize) {
        let points = monitor.waveform
        guard points.count > 1 else { return }
        var path = Path()
        for (index, sample) in points.enumerated() {
            let point = CGPoint(x: CGFloat(index) / CGFloat(points.count - 1) * size.width,
                                y: size.height / 2 - CGFloat(sample) * size.height / 2)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.stroke(path, with: .color(palette.iAmpSpectrumLow), lineWidth: 1)
    }
}

extension IAmpVisualizer.Mode {
    /// Analyzer → oscilloscope → off → analyzer.
    var next: Self {
        switch self { case .spectrum: .oscilloscope; case .oscilloscope: .off; case .off: .spectrum }
    }

    var spokenName: String {
        switch self {
        case .spectrum: String(localized: "Spectrum analyzer")
        case .oscilloscope: String(localized: "Oscilloscope")
        case .off: String(localized: "Off")
        }
    }
}
