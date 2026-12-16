import AVFoundation
import MediaPlayer
import SwiftUI

/// iAmp building blocks: panels, title bar, LCD display, LED time, marquee, buttons, sliders and logo.
/// Every color comes from the runtime palette (`DowntifyPalette.iAmp…`), so an imported theme can recolor them.

// MARK: - Typography

enum IAmpFont {
    /// Bundled pixel font (Pixelify Sans, SIL OFL). Scales with Dynamic Type relative to `style`.
    /// Glyphs it lacks, such as Greek, fall back to the system font.
    static let textFamily = "PixelifySans-Regular"
    /// Bundled seven-segment font (DSEG7 Classic, SIL OFL) for the LED time.
    static let digitFamily = "DSEG7Classic-Bold"

    static func text(_ style: Font.TextStyle = .body, size: CGFloat? = nil) -> Font {
        .custom(textFamily, size: size ?? defaultSize(style), relativeTo: style)
    }

    static func digits(size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(digitFamily, size: size, relativeTo: style)
    }

    private static func defaultSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 30
        case .title: 24
        case .title2: 20
        case .title3: 18
        case .headline, .body: 16
        case .callout: 15
        case .subheadline: 14
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        @unknown default: 16
        }
    }
}

/// Whether the iAmp chrome fits: at accessibility text sizes screens fall back to their standard layout,
/// still in iAmp colors.
enum IAmpLayout {
    static func usesChrome(_ size: DynamicTypeSize) -> Bool { !size.isAccessibilitySize }
}

// MARK: - Panels

/// A raised beveled panel, the basic iAmp window surface.
struct IAmpPanel<Content: View>: View {
    @Environment(\.downtifyPalette) private var palette
    var padding: CGFloat = DowntifyStyle.Space.small
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .iAmpBevel(palette)
    }
}

/// A sunken black "LCD" well for text, time and the visualizer.
struct IAmpDisplay<Content: View>: View {
    @Environment(\.downtifyPalette) private var palette
    var padding: CGFloat = 6
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(palette.iAmpDisplayText)
            .padding(padding)
            .background {
                ZStack {
                    palette.iAmpDisplay
                    IAmpBevelEdges(light: palette.iAmpFaceShadow, dark: palette.iAmpFaceHighlight)
                }
            }
    }
}

/// Striped window title strip with the iAmp mark, a title and an optional close button.
struct IAmpTitleBar: View {
    @Environment(\.downtifyPalette) private var palette
    let title: LocalizedStringKey
    var closeLabel: LocalizedStringKey = "Close"
    var close: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 6) {
            IAmpLogo(size: .small)
            stripes
            Text(title)
                .font(IAmpFont.text(.caption))
                .textCase(.uppercase)
                .foregroundStyle(palette.iAmpTitleBarText)
                .lineLimit(1)
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            stripes
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 14, height: 14)
                        .iAmpBevel(palette)
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.iAmpTitleBarText)
                .downtifyControlTarget()
                .accessibilityLabel(Text(closeLabel))
            }
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 24)
        .background(palette.iAmpTitleBar)
    }

    private var stripes: some View {
        Canvas { context, size in
            var y: CGFloat = size.height / 2 - 4
            while y <= size.height / 2 + 4 {
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                             with: .color(palette.iAmpFaceHighlight))
                y += 3
            }
        }
        .frame(height: 12)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// Small uppercase section label in the title-bar color, used above iAmp lists and panels.
/// UIKit controls SwiftUI cannot restyle (segmented pickers, and navigation titles where the system honors
/// appearance settings) take the pixel font under iAmp. Controls created after a theme change use it.
@MainActor
enum IAmpUIKitAppearance {
    private static var applied: Bool?

    static func apply(_ isIAmp: Bool) {
        guard applied != isIAmp else { return }
        applied = isIAmp
        let navigation = UINavigationBar.appearance()
        let segmented = UISegmentedControl.appearance()
        guard isIAmp, let body = UIFont(name: IAmpFont.textFamily, size: 17),
              let title = UIFont(name: IAmpFont.textFamily, size: 34),
              let segment = UIFont(name: IAmpFont.textFamily, size: 14) else {
            navigation.titleTextAttributes = nil
            navigation.largeTitleTextAttributes = nil
            segmented.setTitleTextAttributes(nil, for: .normal)
            return
        }
        let metrics = UIFontMetrics(forTextStyle: .headline)
        navigation.titleTextAttributes = [.font: metrics.scaledFont(for: body)]
        navigation.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: title)]
        segmented.setTitleTextAttributes([.font: UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: segment)],
                                         for: .normal)
    }
}

/// A text style that follows the theme: the system style normally, the bundled pixel font under iAmp.
struct DowntifyFontModifier: ViewModifier {
    @Environment(\.downtifyPalette) private var palette
    let style: Font.TextStyle
    var bold = false
    var monospacedDigit = false

    func body(content: Content) -> some View {
        var font = palette.isIAmp ? IAmpFont.text(style) : Self.system(style)
        if bold { font = font.bold() }
        if monospacedDigit { font = font.monospacedDigit() }
        return content.font(font)
    }

    private static func system(_ style: Font.TextStyle) -> Font {
        switch style {
        case .largeTitle: .largeTitle
        case .title: .title
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption
        case .caption2: .caption2
        default: .body
        }
    }
}

extension View {
    /// `.font(.headline)` and friends, in the pixel font under iAmp.
    func downtifyFont(_ style: Font.TextStyle, bold: Bool = false, monospacedDigit: Bool = false) -> some View {
        modifier(DowntifyFontModifier(style: style, bold: bold, monospacedDigit: monospacedDigit))
    }
}

/// A screen's section heading: bold title normally, a striped title bar under iAmp.
struct DowntifyHeading: View {
    @Environment(\.downtifyPalette) private var palette
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        if palette.isIAmp {
            IAmpTitleBar(title: title)
        } else {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        }
    }
}

struct IAmpSectionHeader: View {
    @Environment(\.downtifyPalette) private var palette
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(IAmpFont.text(.footnote))
            .textCase(.uppercase)
            .foregroundStyle(palette.iAmpDisplayText)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - LCD text

/// Elapsed or remaining time in LED digits. Tapping switches between them, as the classic player did.
struct IAmpTimeDisplay: View {
    @Environment(\.downtifyPalette) private var palette
    @AppStorage("iamp.time.remaining") private var showsRemaining = false
    let position: TimeInterval
    let duration: TimeInterval?
    var size: CGFloat = 26

    var body: some View {
        Button { if duration != nil { showsRemaining.toggle() } } label: {
            HStack(spacing: 2) {
                Text(verbatim: showsRemaining && duration != nil ? "-" : " ")
                    .font(IAmpFont.text(.title, size: size * 0.8))
                Text(verbatim: Self.digits(displayed))
                    .font(IAmpFont.digits(size: size))
            }
            .foregroundStyle(palette.iAmpDisplayText)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(showsRemaining && duration != nil ? String(localized: "Time remaining") : String(localized: "Time elapsed")))
        .accessibilityValue(Text(verbatim: Duration.seconds(max(0, displayed)).formatted(.units(allowed: [.minutes, .seconds], width: .wide))))
        .accessibilityHint(duration == nil ? Text(verbatim: "") : Text("Switches between elapsed and remaining time"))
    }

    private var displayed: TimeInterval {
        guard showsRemaining, let duration else { return position }
        return max(0, duration - position)
    }

    static func digits(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d", min(total / 60, 99), total % 60)
    }
}

/// Text that scrolls sideways when it doesn't fit, like the classic song title. Static with Reduce Motion.
struct IAmpMarquee: View {
    @Environment(\.downtifyPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    var font: Font = IAmpFont.text(.body)
    @State private var textWidth: CGFloat = 0

    private static let gap: CGFloat = 32
    private static let speed: CGFloat = 30

    var body: some View {
        let label = Text(verbatim: text).font(font).lineLimit(1).fixedSize()
        GeometryReader { proxy in
            Group {
                if textWidth > proxy.size.width, !reduceMotion {
                    TimelineView(.animation) { timeline in
                        let cycle = textWidth + Self.gap
                        let elapsed = CGFloat(timeline.date.timeIntervalSinceReferenceDate) * Self.speed
                        let offset = elapsed.truncatingRemainder(dividingBy: max(cycle, 1))
                        HStack(spacing: Self.gap) { label; label }
                            .offset(x: -offset)
                    }
                } else {
                    Text(verbatim: text).font(font).lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
            .clipped()
        }
        .frame(height: lineHeight)
        .background { label.hidden().background(GeometryReader { measured in
            Color.clear
                .onAppear { textWidth = measured.size.width }
                .onChange(of: measured.size.width) { _, width in textWidth = width }
        }) }
        .foregroundStyle(palette.iAmpDisplayText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }

    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 20
}

// MARK: - Controls

/// Beveled push button: raised at rest, sunken while pressed.
struct IAmpButtonStyle: ButtonStyle {
    @Environment(\.downtifyPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    var minWidth: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(IAmpFont.text(.subheadline))
            .foregroundStyle(isEnabled ? palette.iAmpTitleBarText : palette.iAmpTitleBarText.opacity(0.4))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minWidth: max(minWidth, 28), minHeight: 28)
            .iAmpBevel(palette, raised: !configuration.isPressed)
            .offset(y: configuration.isPressed ? 1 : 0)
            .downtifyControlTarget()
    }
}

/// The app's bordered button: system `.bordered` (or `.borderedProminent`), or a beveled button under iAmp.
struct DowntifyBorderedButtonStyle: PrimitiveButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, prominent: prominent)
    }

    struct StyledButton: View {
        @Environment(\.downtifyPalette) private var palette
        let configuration: Configuration
        let prominent: Bool

        var body: some View {
            if palette.isIAmp {
                Button(configuration).buttonStyle(IAmpButtonStyle())
            } else if prominent {
                Button(configuration).buttonStyle(.borderedProminent)
            } else {
                Button(configuration).buttonStyle(.bordered)
            }
        }
    }
}

extension PrimitiveButtonStyle where Self == DowntifyBorderedButtonStyle {
    /// `.bordered`, beveled under iAmp.
    static var downtifyBordered: DowntifyBorderedButtonStyle { DowntifyBorderedButtonStyle() }
    /// `.borderedProminent`, beveled under iAmp.
    static var downtifyProminent: DowntifyBorderedButtonStyle { DowntifyBorderedButtonStyle(prominent: true) }
}

/// Small toggle button with an LED that lights green when on, like the classic SHUF/REP/EQ switches.
struct IAmpToggleButton: View {
    @Environment(\.downtifyPalette) private var palette
    /// Short caption on the button, such as "SHUF".
    let caption: String
    /// Full name for VoiceOver, such as "Shuffle".
    let label: LocalizedStringKey
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Rectangle()
                    .fill(isOn ? palette.iAmpDisplayText : palette.iAmpDisplayDim)
                    .frame(width: 8, height: 4)
                    .shadow(color: isOn ? palette.iAmpDisplayText.opacity(0.8) : .clear, radius: 2)
                Text(verbatim: caption)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .buttonStyle(IAmpButtonStyle())
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(Text(isOn ? String(localized: "On") : String(localized: "Off")))
    }
}

/// Groove slider with a beveled thumb. Horizontal for position, volume and balance; vertical for EQ bands.
struct IAmpSlider: View {
    @Environment(\.downtifyPalette) private var palette
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double? = nil
    var axis: Axis = .horizontal
    /// Fills the groove from the low end (position) or from the middle (balance, EQ).
    var fillsFromCenter = false
    let label: LocalizedStringKey
    var valueText: (Double) -> String = { String(format: "%.0f%%", $0 * 100) }
    var onEditingChanged: (Bool) -> Void = { _ in }
    /// Double-tap value, such as centre for balance.
    var resetValue: Double? = nil
    /// Thumb size along and across the groove; skin windows pass scaled values.
    var thumbLength: CGFloat = 14
    var thumbThickness: CGFloat = 22
    var grooveThickness: CGFloat = 6
    /// Skin windows size the slider themselves; elsewhere it keeps a comfortable minimum.
    var enforcesMinimumSize = true
    /// When set, the whole groove is drawn in this color for the current value and nothing fills it,
    /// like the classic player's equalizer, volume and balance bars (and its plain position bar).
    var barColor: ((Double) -> Color)? = nil
    @State private var dragging = false

    var body: some View {
        GeometryReader { proxy in
            let length = axis == .horizontal ? proxy.size.width : proxy.size.height
            let travel = max(1, length - thumbLength)
            let fraction = (value - range.lowerBound) / max(range.upperBound - range.lowerBound, .ulpOfOne)
            let thumbOffset = axis == .horizontal ? CGFloat(fraction) * travel : (1 - CGFloat(fraction)) * travel
            ZStack(alignment: axis == .horizontal ? .leading : .top) {
                groove(length: length, fraction: fraction)
                thumb
                    .offset(x: axis == .horizontal ? thumbOffset : 0, y: axis == .vertical ? thumbOffset : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            // High priority, so a vertical slider inside a scroll view or sheet moves instead of scrolling.
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if !dragging { dragging = true; onEditingChanged(true) }
                let location = axis == .horizontal ? drag.location.x : drag.location.y
                var newFraction = Double((location - thumbLength / 2) / travel)
                if axis == .vertical { newFraction = 1 - newFraction }
                set(range.lowerBound + min(max(newFraction, 0), 1) * (range.upperBound - range.lowerBound))
            }.onEnded { _ in
                dragging = false
                onEditingChanged(false)
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                if let resetValue { set(resetValue) }
            })
        }
        .frame(minWidth: enforcesMinimumSize ? (axis == .horizontal ? 60 : DowntifyStyle.minimumControlSize) : nil,
               minHeight: enforcesMinimumSize ? (axis == .horizontal ? DowntifyStyle.minimumControlSize : 100) : nil)
        .accessibilityElement()
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: valueText(value)))
        .accessibilityAdjustableAction { direction in
            let increment = step ?? (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: set(value + increment)
            case .decrement: set(value - increment)
            @unknown default: break
            }
        }
    }

    private func set(_ newValue: Double) {
        var clamped = min(max(newValue, range.lowerBound), range.upperBound)
        if let step { clamped = (clamped / step).rounded() * step }
        if clamped != value { value = clamped }
    }

    private func groove(length: CGFloat, fraction: Double) -> some View {
        let thickness = grooveThickness
        return ZStack(alignment: axis == .horizontal ? .leading : .bottom) {
            if let barColor {
                let color = barColor(value)
                // A lit column: the color, darker toward the long edges.
                Rectangle().fill(color)
                    .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0),
                                                    .init(color: .clear, location: 0.35),
                                                    .init(color: .clear, location: 0.65),
                                                    .init(color: .black.opacity(0.45), location: 1)],
                                            startPoint: axis == .horizontal ? .top : .leading,
                                            endPoint: axis == .horizontal ? .bottom : .trailing))
            } else {
                Rectangle().fill(palette.iAmpDisplay)
                fill(length: length, fraction: fraction)
            }
            IAmpBevelEdges(light: palette.iAmpFaceShadow, dark: palette.iAmpFaceHighlight)
        }
        .frame(width: axis == .horizontal ? length : thickness, height: axis == .horizontal ? thickness : length)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func fill(length: CGFloat, fraction: Double) -> some View {
        let inner = max(0, length - 2)
        let color = palette.iAmpDisplayText.opacity(0.7)
        if fillsFromCenter {
            let size = abs(CGFloat(fraction) - 0.5) * inner
            let start = CGFloat(min(fraction, 0.5)) * inner
            Rectangle().fill(color)
                .frame(width: axis == .horizontal ? size : max(1, grooveThickness - 2),
                       height: axis == .horizontal ? max(1, grooveThickness - 2) : size)
                .offset(x: axis == .horizontal ? start + 1 : 0, y: axis == .vertical ? -(start + 1) : 0)
        } else {
            Rectangle().fill(color)
                .frame(width: axis == .horizontal ? CGFloat(fraction) * inner : max(1, grooveThickness - 2),
                       height: axis == .horizontal ? max(1, grooveThickness - 2) : CGFloat(fraction) * inner)
                .offset(x: axis == .horizontal ? 1 : 0, y: axis == .vertical ? -1 : 0)
        }
    }

    private var thumb: some View {
        Rectangle()
            .fill(palette.iAmpSliderThumb)
            .overlay(IAmpBevelEdges(light: .white.opacity(0.8), dark: palette.iAmpFaceShadow))
            .overlay {
                Rectangle().fill(palette.iAmpFaceShadow.opacity(0.6))
                    .frame(width: axis == .horizontal ? 1 : thumbThickness * 0.5,
                           height: axis == .horizontal ? thumbThickness * 0.5 : 1)
            }
            .frame(width: axis == .horizontal ? thumbLength : thumbThickness,
                   height: axis == .horizontal ? thumbThickness : thumbLength)
            .frame(maxWidth: axis == .vertical ? .infinity : nil, maxHeight: axis == .horizontal ? .infinity : nil)
    }
}

/// The system volume slider (iOS lets apps change volume only through this control), tinted for iAmp.
struct IAmpSystemVolume: UIViewRepresentable {
    @Environment(\.downtifyPalette) private var palette
    /// When set, draws a skin-sized groove and thumb (in points) instead of the tinted system look.
    var skinThumb: CGSize?
    var skinGroove: CGFloat = 4

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsVolumeSlider = true
        context.coordinator.view = view
        if skinThumb != nil {
            // The skin bar's color follows the volume, so recolor it whenever the volume changes.
            context.coordinator.observation = AVAudioSession.sharedInstance()
                .observe(\.outputVolume, options: [.new]) { [weak coordinator = context.coordinator] _, change in
                    guard let volume = change.newValue else { return }
                    DispatchQueue.main.async { coordinator?.recolor(Double(volume)) }
                }
        }
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        view.tintColor = UIColor(palette.iAmpDisplayText)
        if let skinThumb {
            let thumb = Self.thumbImage(size: skinThumb, face: UIColor(palette.iAmpSliderThumb),
                                        shadow: UIColor(palette.iAmpFaceShadow))
            view.setVolumeThumbImage(thumb, for: .normal)
            view.setVolumeThumbImage(thumb, for: .highlighted)
            let palette = palette, groove = skinGroove
            context.coordinator.barImage = { volume in
                Self.groove(height: groove, fill: UIColor(palette.iAmpLevelColor(volume)))
            }
            context.coordinator.recolor(Double(AVAudioSession.sharedInstance().outputVolume))
        } else {
            for case let slider as UISlider in view.subviews {
                slider.minimumTrackTintColor = UIColor(palette.iAmpDisplayText)
                slider.maximumTrackTintColor = UIColor(palette.iAmpSlider)
                slider.thumbTintColor = UIColor(palette.iAmpSliderThumb)
            }
        }
    }

    /// Keeps the classic volume bar colored by the current volume: green when low, red when high.
    @MainActor final class Coordinator {
        weak var view: MPVolumeView?
        var observation: NSKeyValueObservation?
        var barImage: ((Double) -> UIImage)?

        func recolor(_ volume: Double) {
            guard let view, let image = barImage?(volume) else { return }
            view.setMinimumVolumeSliderImage(image, for: .normal)
            view.setMaximumVolumeSliderImage(image, for: .normal)
        }
    }

    private static func thumbImage(size: CGSize, face: UIColor, shadow: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            let rect = CGRect(origin: .zero, size: size)
            face.setFill(); context.fill(rect)
            UIColor.white.withAlphaComponent(0.8).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1, height: size.height))
            shadow.setFill()
            context.fill(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1))
            context.fill(CGRect(x: size.width - 1, y: 0, width: 1, height: size.height))
            context.fill(CGRect(x: size.width / 2, y: size.height * 0.25, width: 1, height: size.height * 0.5))
        }
    }

    /// A lit bar like `IAmpSlider`'s `barColor`: the color, darker toward the top and bottom edges.
    private static func groove(height: CGFloat, fill: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 3, height: height)).image { context in
            fill.setFill(); context.fill(CGRect(x: 0, y: 0, width: 3, height: height))
            let colors = [UIColor.black.withAlphaComponent(0.45).cgColor, UIColor.clear.cgColor,
                          UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.45).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 0.65, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            }
        }.resizableImage(withCapInsets: UIEdgeInsets(top: 0, left: 1, bottom: 0, right: 1))
    }
}

// MARK: - Lists

/// Playlist-editor row background: black, blue when selected. The current song's text uses
/// `iAmpPlaylistCurrent` (see `DowntifyMediaRow`).
struct IAmpListRowBackground: View {
    @Environment(\.downtifyPalette) private var palette
    var isSelected = false

    var body: some View {
        isSelected ? palette.iAmpPlaylistSelection : palette.iAmpPlaylistBackground
    }
}

extension View {
    /// iAmp window chrome for a screen: dark background, title-bar colored navigation bar and tab bar,
    /// and the bundled pixel font as the default.
    func iAmpScreen(_ palette: DowntifyPalette) -> some View {
        self
            .font(IAmpFont.text(.body))
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .toolbarBackground(palette.iAmpTitleBar, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }

    /// `iAmpScreen` when the theme uses iAmp anywhere; unchanged otherwise.
    @ViewBuilder
    func iAmpScreenIfNeeded(_ palette: DowntifyPalette) -> some View {
        if palette.isIAmp {
            iAmpScreen(palette)
                .toolbarBackground(palette.iAmpFrame, for: .tabBar)
        } else {
            self
        }
    }

    /// Wraps content in an iAmp window (title bar over a beveled panel) when the theme uses iAmp.
    @ViewBuilder
    func iAmpWindow(_ palette: DowntifyPalette, title: LocalizedStringKey) -> some View {
        if palette.isIAmp {
            VStack(spacing: 0) {
                IAmpTitleBar(title: title)
                self.padding(4)
            }
            .iAmpBevel(palette)
        } else {
            self
        }
    }

    /// Styles a `List` row as a playlist-editor line.
    /// Form and settings rows under iAmp: flat panel color and dark separators. Apply to a `Group` of sections.
    @ViewBuilder
    func iAmpFormRows(_ palette: DowntifyPalette) -> some View {
        if palette.isIAmp {
            listRowBackground(palette.surface)
                .listRowSeparatorTint(palette.iAmpFaceShadow)
        } else {
            self
        }
    }

    func iAmpListRow(_ palette: DowntifyPalette, isSelected: Bool = false) -> some View {
        self
            .font(IAmpFont.text(.body))
            .listRowBackground(IAmpListRowBackground(isSelected: isSelected))
            .listRowSeparatorTint(palette.iAmpFaceShadow)
    }
}

// MARK: - Logo

/// The iAmp wordmark: an original lightning-bolt mark and beveled italic lettering.
struct IAmpLogo: View {
    enum Size { case small, large }
    @Environment(\.downtifyPalette) private var palette
    var size: Size = .small

    var body: some View {
        HStack(spacing: size == .small ? 2 : 8) {
            IAmpBolt()
                .fill(LinearGradient(colors: [palette.iAmpSpectrumMid, palette.iAmpSpectrumLow],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(IAmpBolt().stroke(palette.iAmpFaceShadow, lineWidth: size == .small ? 0.5 : 1.5))
                .frame(width: size == .small ? 8 : 34, height: size == .small ? 12 : 50)
            if size == .large {
                Text(verbatim: "iAmp")
                    .font(IAmpFont.text(.largeTitle, size: 44).weight(.bold))
                    .italic()
                    .foregroundStyle(LinearGradient(colors: [palette.iAmpTitleBarText, palette.iAmpDisplayText],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: palette.iAmpFaceShadow, radius: 0, x: 2, y: 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "iAmp"))
        .accessibilityHidden(size == .small)
    }
}

/// A simple zig-zag bolt drawn for iAmp.
struct IAmpBolt: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.62, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.08, y: rect.minY + h * 0.58))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.46, y: rect.minY + h * 0.58))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.30, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.92, y: rect.minY + h * 0.38))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.54, y: rect.minY + h * 0.38))
        path.closeSubpath()
        return path
    }
}

#if DEBUG
private struct IAmpKitPreview: View {
    @State private var position = 0.4
    @State private var balance = 0.0
    @State private var band = 3.0

    var body: some View {
        VStack(spacing: 12) {
            IAmpTitleBar(title: "Now Playing", close: {})
            IAmpPanel {
                VStack(alignment: .leading, spacing: 8) {
                    IAmpDisplay {
                        HStack {
                            IAmpTimeDisplay(position: 83, duration: 241)
                            IAmpMarquee(text: "1. Example Artist – A Long Song Title That Scrolls (4:01)")
                        }
                    }
                    IAmpSlider(value: $position, label: "Position")
                    HStack {
                        IAmpToggleButton(caption: "SHUF", label: "Shuffle", isOn: true) {}
                        IAmpToggleButton(caption: "REP", label: "Repeat", isOn: false) {}
                        IAmpSlider(value: $balance, range: -1...1, fillsFromCenter: true, label: "Balance", resetValue: 0)
                    }
                    IAmpSlider(value: $band, range: -12...12, axis: .vertical, fillsFromCenter: true, label: LocalizedStringKey(String("60 Hz")))
                        .frame(width: 30, height: 120)
                }
            }
            IAmpLogo(size: .large)
        }
        .padding()
    }
}

#Preview("iAmp kit") {
    IAmpKitPreview()
        .downtifyAppearance(.dark, theme: try? DowntifyTheme.bundled("iamp"))
        .background(Color(red: 0.11, green: 0.11, blue: 0.16))
}
#endif
