import SwiftUI

/// Classic-player window building blocks laid out in skin units: a main window is 275 × 116 units, as on the
/// classic desktop player, scaled up to the available width. Everything is drawn here; no images are used.

/// Converts skin units to points for the current width.
struct IAmpSkinScale {
    let factor: CGFloat
    func callAsFunction(_ units: CGFloat) -> CGFloat { units * factor }
}

/// A fixed-aspect window in skin units. Children place themselves with `skinFrame`.
struct IAmpSkinCanvas<Content: View>: View {
    var width: CGFloat = 275
    var height: CGFloat = 116
    var maxScale: CGFloat = 2.4
    @ViewBuilder var content: (IAmpSkinScale) -> Content

    var body: some View {
        GeometryReader { proxy in
            let scale = IAmpSkinScale(factor: min(proxy.size.width / width, maxScale))
            ZStack(alignment: .topLeading) {
                content(scale)
            }
            .frame(width: scale(width), height: scale(height), alignment: .topLeading)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: width * maxScale)
        .aspectRatio(width / height, contentMode: .fit)
    }
}

extension View {
    /// Places the view at `x, y` with size `w × h`, in skin units, inside an `IAmpSkinCanvas`.
    func skinFrame(_ scale: IAmpSkinScale, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> some View {
        frame(width: scale(w), height: scale(h))
            .offset(x: scale(x), y: scale(y))
    }
}

/// Window face: frame color with a raised two-tone edge, plus an inner groove a few units in.
struct IAmpSkinFace: View {
    @Environment(\.downtifyPalette) private var palette

    var body: some View {
        ZStack {
            palette.iAmpFrame
            IAmpBevelEdges(light: palette.iAmpFaceHighlight, dark: palette.iAmpFaceShadow, width: 1)
        }
    }
}

/// Striped title bar with centered caption and the three window buttons at the right; only close acts.
struct IAmpSkinTitleBar: View {
    @Environment(\.downtifyPalette) private var palette
    let scale: IAmpSkinScale
    let caption: String
    var closeLabel: LocalizedStringKey = "Close"
    var close: (() -> Void)?

    var body: some View {
        ZStack {
            palette.iAmpTitleBar
            HStack(spacing: scale(3)) {
                stripes
                Text(verbatim: caption)
                    .font(IAmpFont.text(.caption2, size: scale(7)))
                    .foregroundStyle(palette.iAmpTitleBarText)
                    .lineLimit(1)
                    .fixedSize()
                stripes
                Color.clear.frame(width: scale(close == nil ? 0 : 27))
            }
            .padding(.horizontal, scale(6))
            if let close {
                HStack(spacing: scale(1)) {
                    windowBox(symbol: nil)
                    windowBox(symbol: nil)
                    Button(action: close) {
                        // A larger touch area than the 9-unit box.
                        windowBox(symbol: "xmark")
                            .padding(scale(6))
                            .contentShape(Rectangle())
                            .padding(-scale(6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(closeLabel))
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, scale(3))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var stripes: some View {
        Canvas { context, size in
            var y: CGFloat = size.height / 2 - scale(3)
            for _ in 0..<4 {
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: max(1, scale(1)))),
                             with: .color(palette.iAmpTitleBarText.opacity(0.45)))
                y += scale(2)
            }
        }
        .accessibilityHidden(true)
    }

    private func windowBox(symbol: String?) -> some View {
        ZStack {
            palette.iAmpFrame
            IAmpBevelEdges(light: palette.iAmpFaceHighlight, dark: palette.iAmpFaceShadow)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: scale(5), weight: .black))
                    .foregroundStyle(palette.iAmpTitleBarText)
            }
        }
        .frame(width: scale(9), height: scale(9))
        .accessibilityHidden(symbol == nil)
    }
}

/// Black LCD inset with a sunken edge.
struct IAmpSkinLCD: View {
    @Environment(\.downtifyPalette) private var palette

    var body: some View {
        ZStack {
            palette.iAmpDisplay
            IAmpBevelEdges(light: palette.iAmpFaceShadow, dark: palette.iAmpFaceHighlight)
        }
        .accessibilityHidden(true)
    }
}

/// Small LCD caption text in skin units (kbps, khz, mono, stereo).
struct IAmpSkinText: View {
    @Environment(\.downtifyPalette) private var palette
    let scale: IAmpSkinScale
    let text: String
    var size: CGFloat = 6
    var lit = true

    var body: some View {
        Text(verbatim: text)
            .font(IAmpFont.text(.caption2, size: scale(size)))
            .foregroundStyle(lit ? palette.iAmpDisplayText : palette.iAmpDisplayDim)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

/// Beveled skin button with an SF Symbol or a caption, sunken while pressed.
struct IAmpSkinButtonStyle: ButtonStyle {
    let scale: IAmpSkinScale

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, scale: scale)
    }

    private struct Face: View {
        @Environment(\.downtifyPalette) private var palette
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let scale: IAmpSkinScale

        var body: some View {
            configuration.label
                .font(.system(size: scale(8), weight: .black))
                .foregroundStyle(palette.iAmpTitleBarText.opacity(isEnabled ? 1 : 0.4))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    ZStack {
                        palette.iAmpFaceHighlight.opacity(configuration.isPressed ? 0.5 : 1)
                        IAmpBevelEdges(light: configuration.isPressed ? palette.iAmpFaceShadow : .white.opacity(0.55),
                                       dark: configuration.isPressed ? .white.opacity(0.4) : palette.iAmpFaceShadow,
                                       width: max(1, scale(1)))
                    }
                }
                .offset(y: configuration.isPressed ? 1 : 0)
                .contentShape(Rectangle())
        }
    }
}

/// Toggle with a small LED to the left of its caption (EQ, PL, SHUFFLE).
struct IAmpSkinToggle: View {
    @Environment(\.downtifyPalette) private var palette
    let scale: IAmpSkinScale
    let caption: String
    let label: LocalizedStringKey
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: scale(2)) {
                Rectangle()
                    .fill(isOn ? palette.iAmpDisplayText : palette.iAmpDisplayDim)
                    .frame(width: scale(3), height: scale(3))
                Text(verbatim: caption)
                    .font(IAmpFont.text(.caption2, size: scale(6)))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .buttonStyle(IAmpSkinButtonStyle(scale: scale))
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(isOn ? String(localized: "On") : String(localized: "Off")))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// Play state indicator in the LCD: triangle, two bars or a square.
struct IAmpSkinPlayState: View {
    enum State { case playing, paused, stopped }
    @Environment(\.downtifyPalette) private var palette
    let state: State

    var body: some View {
        Canvas { context, size in
            let color = GraphicsContext.Shading.color(palette.iAmpDisplayText)
            let w = size.width, h = size.height
            switch state {
            case .playing:
                var path = Path()
                path.move(to: CGPoint(x: w * 0.2, y: h * 0.1))
                path.addLine(to: CGPoint(x: w * 0.9, y: h * 0.5))
                path.addLine(to: CGPoint(x: w * 0.2, y: h * 0.9))
                path.closeSubpath()
                context.fill(path, with: color)
            case .paused:
                context.fill(Path(CGRect(x: w * 0.15, y: h * 0.15, width: w * 0.25, height: h * 0.7)), with: color)
                context.fill(Path(CGRect(x: w * 0.6, y: h * 0.15, width: w * 0.25, height: h * 0.7)), with: color)
            case .stopped:
                context.fill(Path(CGRect(x: w * 0.15, y: h * 0.15, width: w * 0.7, height: h * 0.7)), with: color)
            }
        }
        .accessibilityHidden(true)
    }
}
