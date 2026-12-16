import SwiftUI

/// Six-band equalizer with a draggable curve and presets, in the style of familiar streaming apps.
/// Every color, the card shape and the font follow the runtime theme (see docs/RUNTIME_THEMES.md).
struct EqualizerView: View {
    @ObservedObject var playback: PlaybackController
    var showsDoneButton = false
    @Environment(\.downtifyPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var equalizer: PlaybackEqualizer { playback.equalizer }

    var body: some View {
        ScrollView {
            if palette.iAmp("player") && IAmpLayout.usesChrome(dynamicTypeSize) {
                IAmpEqualizerWindow(playback: playback)
                    .padding(DowntifyStyle.Space.regular)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            } else {
                standardContent
            }
        }
        .downtifyScrollEndClearance()
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Reset") {
                    var updated = equalizer
                    updated.apply(.flat)
                    playback.setEqualizer(updated)
                }
                .disabled(equalizer.isFlat)
            }
            if showsDoneButton {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
            }
        }
    }

    private var standardContent: some View {
            VStack(alignment: .leading, spacing: DowntifyStyle.Space.large) {
                Toggle(isOn: Binding(get: { equalizer.enabled }, set: { enabled in
                    var updated = equalizer
                    updated.enabled = enabled
                    playback.setEqualizer(updated)
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Equalizer").downtifyFont(.headline)
                        Text("Shape the sound to your headphones and taste.")
                            .downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
                    }
                }
                .tint(palette.brand)
                .accessibilityIdentifier("equalizer.toggle")

                EqualizerGraph(gains: equalizer.gains, enabled: equalizer.enabled) { band, gain in
                    var updated = equalizer
                    updated.enabled = true
                    updated.setGain(gain, at: band)
                    playback.setEqualizer(updated)
                }
                .frame(height: 260)
                .padding(palette.cardPadding(default: DowntifyStyle.Space.regular))
                .background(palette.surface,
                            in: RoundedRectangle(cornerRadius: palette.cardCornerRadius(default: 12), style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    Text("Presets").downtifyFont(.title3, bold: true).accessibilityAddTraits(.isHeader)
                        .padding(.bottom, DowntifyStyle.Space.small)
                    ForEach(EqualizerPreset.allCases) { preset in
                        Button {
                            var updated = equalizer
                            updated.enabled = true
                            updated.apply(preset)
                            playback.setEqualizer(updated)
                        } label: {
                            HStack {
                                Text(LocalizedStringKey(preset.name))
                                    .foregroundStyle(equalizer.preset == preset && equalizer.enabled
                                                     ? AnyShapeStyle(palette.equalizerAccent) : AnyShapeStyle(.primary))
                                Spacer()
                                if equalizer.preset == preset {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(palette.equalizerAccent)
                                }
                            }
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(equalizer.preset == preset ? .isSelected : [])
                        Divider().opacity(0.4)
                    }
                }
            }
            .padding(DowntifyStyle.Space.regular)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
    }
}

/// iAmp equalizer window on the classic 275 × 116 grid: ON switch, PRESETS menu, curve display and the
/// band sliders with their dB scale. Only what the app's equalizer supports: six bands, no preamp, no auto mode.
struct IAmpEqualizerWindow: View {
    @ObservedObject var playback: PlaybackController
    /// Hides the window when it's stacked under the player; nil on the Equalizer screen.
    var close: (() -> Void)?
    @Environment(\.downtifyPalette) private var palette

    private var equalizer: PlaybackEqualizer { playback.equalizer }

    var body: some View {
        IAmpSkinCanvas { k in
            IAmpSkinFace().skinFrame(k, 0, 0, 275, 116)
            IAmpSkinTitleBar(scale: k, caption: "iAMP EQUALIZER", closeLabel: "Close equalizer window", close: close)
                .skinFrame(k, 0, 0, 275, 14)
            IAmpSkinToggle(scale: k, caption: "ON", label: "Equalizer", isOn: equalizer.enabled) {
                update { $0.enabled.toggle() }
            }
            .accessibilityIdentifier("equalizer.toggle")
            .skinFrame(k, 14, 18, 26, 12)
            Menu {
                ForEach(EqualizerPreset.allCases) { preset in
                    Button {
                        update { $0.enabled = true; $0.apply(preset) }
                    } label: {
                        if equalizer.preset == preset {
                            Label(LocalizedStringKey(preset.name), systemImage: "checkmark")
                        } else {
                            Text(LocalizedStringKey(preset.name))
                        }
                    }
                }
            } label: {
                Text(verbatim: "PRESETS").font(IAmpFont.text(.caption2, size: k(6)))
            }
            .buttonStyle(IAmpSkinButtonStyle(scale: k))
            .menuStyle(.button)
            .accessibilityLabel("Presets")
            .accessibilityValue(equalizer.preset.map { Text(LocalizedStringKey($0.name)) } ?? Text("Custom"))
            .skinFrame(k, 217, 18, 44, 12)

            IAmpSkinLCD().skinFrame(k, 86, 17, 113, 19)
            curve(k).skinFrame(k, 87, 18, 111, 17)

            // dB scale beside the first band, as on the classic window.
            scaleLabel(k, "+12 dB").skinFrame(k, 42, 38, 32, 7)
            scaleLabel(k, "0 dB").skinFrame(k, 42, 66, 32, 7)
            scaleLabel(k, "−12 dB").skinFrame(k, 42, 94, 32, 7)

            // Six bands spread over the classic ten-band area (x 78 to 254), each a 14 × 63 bar.
            ForEach(PlaybackEqualizer.frequencies.indices, id: \.self) { band in
                let x = 78 + CGFloat(band) * Self.bandPitch
                IAmpSlider(value: Binding(get: { equalizer.gains[band] },
                                          set: { gain in update { $0.enabled = true; $0.setGain(gain, at: band) } }),
                           range: PlaybackEqualizer.gainRange, step: 0.5, axis: .vertical,
                           label: LocalizedStringKey(EqualizerGraph.spokenLabels[band]),
                           valueText: Self.gainText, resetValue: 0,
                           thumbLength: k(11), thumbThickness: k(11), grooveThickness: k(10), enforcesMinimumSize: false,
                           barColor: levelColor)
                    .skinFrame(k, x, 38, 14, 63)
                Text(verbatim: EqualizerGraph.shortLabels[band])
                    .font(IAmpFont.text(.caption2, size: k(6)))
                    .foregroundStyle(palette.iAmpTitleBarText)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                    .skinFrame(k, x - 8, 104, 30, 7)
            }
        }
    }

    private static let bandPitch: CGFloat = (254 - 78 - 14) / 5

    private func scaleLabel(_ k: IAmpSkinScale, _ text: String) -> some View {
        Text(verbatim: text)
            .font(IAmpFont.text(.caption2, size: k(5.5)))
            .foregroundStyle(palette.iAmpTitleBarText)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityHidden(true)
    }

    /// Bar color for a gain: the 16-step level ramp, green at −12 dB through yellow to red at +12 dB.
    /// Dimmed while the equalizer is off.
    private func levelColor(_ gain: Double) -> Color {
        let maxGain = PlaybackEqualizer.gainRange.upperBound
        let color = palette.iAmpLevelColor((gain / maxGain + 1) / 2)
        return equalizer.enabled ? color : color.opacity(0.4)
    }

    /// The band gains as a smooth one-unit line on the LCD, colored by height with the level ramp.
    private func curve(_ k: IAmpSkinScale) -> some View {
        Canvas { context, size in
            let gains = equalizer.gains
            guard gains.count > 1 else { return }
            let maxGain = PlaybackEqualizer.gainRange.upperBound
            var mid = Path()
            mid.move(to: CGPoint(x: 0, y: size.height / 2))
            mid.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(mid, with: .color(palette.iAmpSpectrumPeak.opacity(0.5)), lineWidth: max(1, k(0.5)))
            let inset = k(1)
            let points = gains.enumerated().map { index, gain in
                CGPoint(x: size.width * CGFloat(index) / CGFloat(gains.count - 1),
                        y: size.height / 2 - CGFloat(gain / maxGain) * (size.height / 2 - inset))
            }
            // Catmull-Rom through the band points, as cubic Béziers.
            var path = Path()
            path.move(to: points[0])
            for index in 0..<(points.count - 1) {
                let p0 = points[max(index - 1, 0)], p1 = points[index]
                let p2 = points[index + 1], p3 = points[min(index + 2, points.count - 1)]
                path.addCurve(to: p2,
                              control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                              control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
            }
            let shading: GraphicsContext.Shading = equalizer.enabled
                ? .linearGradient(palette.iAmpLevelGradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height))
                : .color(palette.iAmpDisplayDim)
            context.stroke(path, with: shading, lineWidth: max(1, k(1)))
        }
        .accessibilityHidden(true)
    }

    private func update(_ change: (inout PlaybackEqualizer) -> Void) {
        var updated = equalizer
        change(&updated)
        playback.setEqualizer(updated)
    }

    private static func gainText(_ gain: Double) -> String {
        let value = gain.formatted(.number.precision(.fractionLength(0...1)))
        return gain > 0 ? "+\(value) dB" : "\(value) dB"
    }
}

/// The band curve: drag a point (or anywhere near its column) up or down to change that band.
struct EqualizerGraph: View {
    let gains: [Double]
    let enabled: Bool
    let onChange: (Int, Double) -> Void
    @Environment(\.downtifyPalette) private var palette
    @State private var activeBand: Int?

    private static let labels = ["60Hz", "150Hz", "400Hz", "1kHz", "2.4kHz", "15kHz"]
    static let shortLabels = ["60", "150", "400", "1K", "2.4K", "15K"]
    static let spokenLabels = ["60 hertz", "150 hertz", "400 hertz", "1 kilohertz", "2.4 kilohertz", "15 kilohertz"]
    private let maxGain = PlaybackEqualizer.gainRange.upperBound

    var body: some View {
        GeometryReader { proxy in
            let labelHeight: CGFloat = 24
            // Room on the left for the dB scale, so labels never sit under a point.
            let leading: CGFloat = 52, trailing: CGFloat = 20
            let plotHeight = proxy.size.height - labelHeight
            let points = gains.indices.map { band -> CGPoint in
                let x = leading + (proxy.size.width - leading - trailing) * CGFloat(band) / CGFloat(max(gains.count - 1, 1))
                return CGPoint(x: x, y: y(for: gains[band], height: plotHeight))
            }
            let color = enabled ? palette.equalizerAccent : palette.equalizerGrid
            let grid = palette.equalizerGrid
            ZStack(alignment: .topLeading) {
                ForEach([maxGain, 0, -maxGain], id: \.self) { gain in
                    let lineY = y(for: gain, height: plotHeight)
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: lineY))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: lineY))
                    }
                    .stroke(grid.opacity(gain == 0 ? 0.45 : 0.2),
                            style: StrokeStyle(lineWidth: 1, dash: gain == 0 ? [] : [4, 4]))
                    Text(verbatim: gain > 0 ? "+\(Int(gain)) dB" : "\(Int(gain)) dB")
                        .downtifyFont(.caption2)
                        .foregroundStyle(grid)
                        .position(x: 22, y: lineY + (gain > 0 ? 9 : -9))
                }
                curve(points, closeTo: plotHeight, width: proxy.size.width)
                    .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                curve(points, closeTo: nil, width: proxy.size.width)
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                ForEach(points.indices, id: \.self) { band in
                    // A ring in the card color keeps the handle distinct from a curve of the same color.
                    Circle()
                        .fill(enabled ? palette.equalizerHandle : grid)
                        .overlay(Circle().strokeBorder(palette.surface, lineWidth: 2))
                        .frame(width: activeBand == band ? 22 : 16, height: activeBand == band ? 22 : 16)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                        .position(points[band])
                    if activeBand == band {
                        Text(verbatim: gainText(gains[band]))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(palette.elevated, in: Capsule())
                            .foregroundStyle(.primary)
                            .position(x: points[band].x, y: max(10, points[band].y - 24))
                    }
                    Text(verbatim: Self.labels[band])
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(grid)
                        .position(x: points[band].x, y: plotHeight + labelHeight / 2 + 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let band = activeBand ?? nearestBand(to: value.startLocation.x, points: points)
                    if activeBand == nil { activeBand = band }
                    let clampedY = min(max(value.location.y, 0), plotHeight)
                    onChange(band, gain(for: clampedY, height: plotHeight))
                }
                .onEnded { _ in activeBand = nil })
            .sensoryFeedback(.selection, trigger: activeBand.map { gains[$0] })
        }
        .accessibilityRepresentation {
            VStack {
                ForEach(gains.indices, id: \.self) { band in
                    Slider(value: Binding(get: { gains[band] }, set: { onChange(band, $0) }),
                           in: PlaybackEqualizer.gainRange, step: 0.5) {
                        Text(verbatim: Self.spokenLabels[band])
                    }
                    .accessibilityValue(Text(verbatim: gainText(gains[band])))
                }
            }
        }
    }

    private func y(for gain: Double, height: CGFloat) -> CGFloat {
        let padding: CGFloat = 14
        return height / 2 - CGFloat(gain / maxGain) * (height / 2 - padding)
    }

    private func gain(for y: CGFloat, height: CGFloat) -> Double {
        let padding: CGFloat = 14
        return Double((height / 2 - y) / (height / 2 - padding)) * maxGain
    }

    private func nearestBand(to x: CGFloat, points: [CGPoint]) -> Int {
        points.indices.min { abs(points[$0].x - x) < abs(points[$1].x - x) } ?? 0
    }

    private func gainText(_ gain: Double) -> String {
        let value = gain.formatted(.number.precision(.fractionLength(0...1)))
        return gain > 0 ? "+\(value) dB" : "\(value) dB"
    }

    /// Smooth curve through the points (Catmull-Rom as cubic Béziers), extended flat to both edges.
    private func curve(_ points: [CGPoint], closeTo bottom: CGFloat?, width: CGFloat) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: CGPoint(x: 0, y: first.y))
            path.addLine(to: first)
            for index in 0..<(points.count - 1) {
                let p0 = points[max(index - 1, 0)], p1 = points[index]
                let p2 = points[index + 1], p3 = points[min(index + 2, points.count - 1)]
                let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
                let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
                path.addCurve(to: p2, control1: c1, control2: c2)
            }
            path.addLine(to: CGPoint(x: width, y: last.y))
            if let bottom {
                path.addLine(to: CGPoint(x: width, y: bottom))
                path.addLine(to: CGPoint(x: 0, y: bottom))
                path.closeSubpath()
            }
        }
    }
}
