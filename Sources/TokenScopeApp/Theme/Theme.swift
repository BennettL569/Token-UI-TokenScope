import AppKit
import SwiftUI
import TokenScopeCore

// MARK: - Design Tokens

enum ScopeMetrics {
    static let cornerRadius: CGFloat = 10
    static let innerCornerRadius: CGFloat = 6
    static let cardPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 16
    static let pageHorizontalPadding: CGFloat = 24
    static let pageVerticalPadding: CGFloat = 20
}

enum ScopePalette {
    /// Adaptive dynamic color built from explicit sRGB light/dark components so every custom color
    /// stays legible and calm across Light Mode, Dark Mode, and system appearance changes.
    static func adaptive(
        light: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat),
        dark: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
        })
    }

    /// Single restrained accent color (Steel Cobalt): >= 5.4:1 on light cards, >= 6.8:1 on dark cards.
    static let accent = adaptive(
        light: (0.16, 0.41, 0.77, 1.0),
        dark: (0.43, 0.66, 0.96, 1.0)
    )

    /// Native macOS window canvas background; supports desktop tinting and both appearances.
    static let canvasBackground = Color(nsColor: .windowBackgroundColor)

    /// Subtle elevated card surface over the window background. Translucent on dark so macOS
    /// desktop tinting harmonizes naturally; crisp elevated white on light.
    static let cardFill = adaptive(
        light: (1.0, 1.0, 1.0, 0.86),
        dark: (1.0, 1.0, 1.0, 0.055)
    )

    /// Higher-contrast card surface when the user enables Increase Contrast.
    static let cardFillHighContrast = adaptive(
        light: (1.0, 1.0, 1.0, 1.0),
        dark: (0.16, 0.16, 0.18, 1.0)
    )

    /// Recessed subtle fill for progress tracks, code/log wells, and secondary inset surfaces.
    static let insetFill = adaptive(
        light: (0.0, 0.0, 0.0, 0.045),
        dark: (1.0, 1.0, 1.0, 0.065)
    )

    /// Quiet hairline card border.
    static let cardBorder = adaptive(
        light: (0.0, 0.0, 0.0, 0.09),
        dark: (1.0, 1.0, 1.0, 0.10)
    )

    /// Subtle brightened border used when hovering an interactive metric card.
    static let cardHoverBorder = adaptive(
        light: (0.16, 0.41, 0.77, 0.30),
        dark: (0.43, 0.66, 0.96, 0.34)
    )

    /// Soft top-edge highlight inside interactive cards for tactile depth.
    static let cardSpecularHighlight = adaptive(
        light: (1.0, 1.0, 1.0, 0.75),
        dark: (1.0, 1.0, 1.0, 0.12)
    )

    /// Subtle hover wash for secondary ledger cells.
    static let cellHoverFill = adaptive(
        light: (0.16, 0.41, 0.77, 0.04),
        dark: (0.43, 0.66, 0.96, 0.065)
    )

    /// Reinforced border for Increase Contrast accessibility mode.
    static let cardBorderHighContrast = adaptive(
        light: (0.0, 0.0, 0.0, 0.28),
        dark: (1.0, 1.0, 1.0, 0.30)
    )

    static let separator = Color(nsColor: .separatorColor)

    // Calm 3-series chart palette (colorblind-distinct hues and luminances):
    // Cache = muted teal-sage (reused base), Input = restrained cobalt, Output = warm ochre.
    static let chartInput = accent
    static let chartOutput = adaptive(
        light: (0.76, 0.43, 0.16, 1.0),
        dark: (0.89, 0.60, 0.33, 1.0)
    )
    static let chartCache = adaptive(
        light: (0.16, 0.56, 0.54, 1.0),
        dark: (0.34, 0.74, 0.71, 1.0)
    )

    // Semantic status colors (system-adaptive for Light, Dark, and Increased Contrast).
    static let statusSuccess = Color(nsColor: .systemGreen)
    static let statusWarning = Color(nsColor: .systemOrange)
    static let statusDanger = Color(nsColor: .systemRed)
}

// MARK: - Per-Tool Palette (Data Encoding Only)

extension ToolKind {
    /// A calm, distinct adaptive color for each of the 11 tools, balanced across the hue circle so
    /// every tool stays distinguishable in both Light and Dark Mode without neon saturation.
    var displayColor: Color {
        switch self {
        case .claudeCode:
            return ScopePalette.adaptive(light: (0.07, 0.54, 0.54, 1), dark: (0.26, 0.72, 0.72, 1))
        case .codeX:
            return ScopePalette.adaptive(light: (0.18, 0.40, 0.78, 1), dark: (0.38, 0.60, 0.96, 1))
        case .hermes:
            return ScopePalette.adaptive(light: (0.48, 0.32, 0.72, 1), dark: (0.67, 0.52, 0.90, 1))
        case .openClaw:
            return ScopePalette.adaptive(light: (0.78, 0.41, 0.15, 1), dark: (0.91, 0.56, 0.30, 1))
        case .openCode:
            return ScopePalette.adaptive(light: (0.16, 0.53, 0.34, 1), dark: (0.32, 0.72, 0.50, 1))
        case .qoder:
            return ScopePalette.adaptive(light: (0.72, 0.24, 0.47, 1), dark: (0.88, 0.44, 0.65, 1))
        case .zCode:
            return ScopePalette.adaptive(light: (0.65, 0.48, 0.08, 1), dark: (0.84, 0.68, 0.26, 1))
        case .deepSeekHarness:
            return ScopePalette.adaptive(light: (0.36, 0.43, 0.52, 1), dark: (0.58, 0.65, 0.75, 1))
        case .antigravity:
            return ScopePalette.adaptive(light: (0.39, 0.55, 0.14, 1), dark: (0.58, 0.75, 0.32, 1))
        case .miniMaxCode:
            return ScopePalette.adaptive(light: (0.75, 0.24, 0.24, 1), dark: (0.90, 0.43, 0.43, 1))
        case .kimiCode:
            return ScopePalette.adaptive(light: (0.27, 0.29, 0.66, 1), dark: (0.50, 0.52, 0.88, 1))
        }
    }
}

// MARK: - Main-Actor Safe Formatters

@MainActor
enum ScopeFormat {
    private static let tokenFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        return formatter
    }()

    private static let percentFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func tokens(_ value: Int) -> String {
        tokenFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func percent(_ value: Double) -> String {
        percentFormatter.string(from: NSNumber(value: value)) ?? "0%"
    }

    static func date(_ value: Date) -> String {
        isoDateFormatter.string(from: value)
    }

    /// Compact axis tick label for Swift Charts (e.g. `0`, `12K`, `1.4M`).
    static func compactTokens(_ value: Int) -> String {
        let absValue = abs(value)
        if absValue >= 1_000_000_000 {
            return String(format: "%.1fB", Double(value) / 1_000_000_000)
        }
        if absValue >= 1_000_000 {
            let scaled = Double(value) / 1_000_000
            return scaled >= 10 ? String(format: "%.0fM", scaled) : String(format: "%.1fM", scaled)
        }
        if absValue >= 1_000 {
            let scaled = Double(value) / 1_000
            return scaled >= 10 ? String(format: "%.0fK", scaled) : String(format: "%.1fK", scaled)
        }
        return "\(value)"
    }
}

// MARK: - Theme Environment

struct ScopeTheme: Equatable {
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast

    var isHighContrast: Bool { contrast == .increased }
    var cardFill: Color { isHighContrast ? ScopePalette.cardFillHighContrast : ScopePalette.cardFill }
    var cardBorder: Color { isHighContrast ? ScopePalette.cardBorderHighContrast : ScopePalette.cardBorder }
    var cardHoverBorder: Color { isHighContrast ? ScopePalette.accent : ScopePalette.cardHoverBorder }
}

private struct ScopeThemeKey: EnvironmentKey {
    static let defaultValue = ScopeTheme(scheme: .light, contrast: .standard)
}

extension EnvironmentValues {
    var scopeTheme: ScopeTheme {
        get { self[ScopeThemeKey.self] }
        set { self[ScopeThemeKey.self] = newValue }
    }
}

struct ScopeThemeReader<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    var content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content.environment(\.scopeTheme, ScopeTheme(scheme: colorScheme, contrast: colorSchemeContrast))
    }
}

// MARK: - Reusable Surfaces & Controls

/// Quiet macOS surface container: subtle adaptive fill, single consistent continuous corner radius,
/// hairline border, and optional pointer hover lift + subtle accent sheen for metric cards.
struct ScopeCard<Content: View>: View {
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    let padding: CGFloat
    let interactive: Bool
    let showsAccentSheen: Bool
    let content: Content

    init(
        padding: CGFloat = ScopeMetrics.cardPadding,
        interactive: Bool = false,
        showsAccentSheen: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.interactive = interactive
        self.showsAccentSheen = showsAccentSheen
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ScopeMetrics.cornerRadius, style: .continuous)
        let hoverActive = interactive && isHovered
        let isDark = theme.scheme == .dark

        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(theme.cardFill)
                    if showsAccentSheen && !theme.isHighContrast {
                        LinearGradient(
                            colors: [
                                ScopePalette.accent.opacity(
                                    isDark
                                        ? (hoverActive ? 0.13 : 0.075)
                                        : (hoverActive ? 0.075 : 0.04)
                                ),
                                ScopePalette.chartCache.opacity(isDark ? 0.03 : 0.015),
                                .clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                }
            }
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    hoverActive ? theme.cardHoverBorder : theme.cardBorder,
                    lineWidth: theme.isHighContrast ? 1.5 : 1
                )
            )
            .overlay {
                if showsAccentSheen && !theme.isHighContrast {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                ScopePalette.cardSpecularHighlight.opacity(hoverActive ? 0.9 : 0.55),
                                .clear
                            ],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                }
            }
            .modifier(HoverLift(isEnabled: interactive, isHovered: $isHovered, isDark: isDark, reduceMotion: reduceMotion))
    }
}

/// The pointer lift of an interactive card. Cards that aren't interactive — among them the ones that
/// hold tables of up to 2,000 rows — get no shadow, transform or hover tracking at all.
private struct HoverLift: ViewModifier {
    let isEnabled: Bool
    @Binding var isHovered: Bool
    let isDark: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .shadow(
                    color: Color.black.opacity(isDark ? (isHovered ? 0.30 : 0.10) : (isHovered ? 0.075 : 0.02)),
                    radius: isHovered ? 12 : 3,
                    x: 0,
                    y: isHovered ? 4 : 1
                )
                .scaleEffect(isHovered && !reduceMotion ? 1.008 : 1.0)
                .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.hover, value: isHovered)
                .onHover { hovering in
                    if isHovered != hovering { isHovered = hovering }
                }
        } else {
            content
        }
    }
}

/// Plain, restrained screen header: system semibold title and secondary subtitle.
struct PageHeader<Accessory: View>: View {
    let title: String
    let subtitle: String
    let accessory: Accessory

    init(title: String, subtitle: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.subheadline.weight(.regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory
        }
    }
}

extension PageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Thin capsule progress bar with neutral inset track, smooth appear & value-change animation,
/// and accessible value reporting.
struct ThinMeterBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fraction: Double
    let tint: Color
    var appearDelay: Double = 0
    @State private var displayedFraction: Double = 0
    @State private var hasAppeared = false

    private var clamped: Double {
        min(max(fraction, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ScopePalette.insetFill)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.92), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: displayedFraction > 0.001 ? max(4, proxy.size.width * displayedFraction) : 0)
                    .opacity(displayedFraction > 0.001 ? 1 : 0)
            }
        }
        .frame(height: 6)
        .onAppear {
            guard !hasAppeared else { return }
            hasAppeared = true
            if reduceMotion {
                displayedFraction = clamped
            } else {
                withAnimation(ScopeMotion.meter.delay(appearDelay)) {
                    displayedFraction = clamped
                }
            }
        }
        .onChange(of: clamped) { _, next in
            if reduceMotion {
                displayedFraction = next
            } else {
                withAnimation(ScopeMotion.meter) {
                    displayedFraction = next
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue("\(Int((clamped * 100).rounded()))%")
    }
}

/// Semantic inline banner for warnings, errors, and status notices.
struct InlineNoticeBanner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var iconBounceCount = 0

    enum Tone {
        case warning
        case error
        case success
        case info

        var color: Color {
            switch self {
            case .warning: return ScopePalette.statusWarning
            case .error: return ScopePalette.statusDanger
            case .success: return ScopePalette.statusSuccess
            case .info: return ScopePalette.accent
            }
        }

        var icon: String {
            switch self {
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
            }
        }
    }

    let tone: Tone
    let title: String?
    let message: String

    init(tone: Tone, title: String? = nil, message: String) {
        self.tone = tone
        self.title = title
        self.message = message
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ScopeMetrics.innerCornerRadius, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: tone.icon)
                .font(.subheadline)
                .foregroundStyle(tone.color)
                .symbolEffect(.bounce, value: iconBounceCount)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                }
                Text(message)
                    .font(.caption.weight(.regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.color.opacity(0.08), in: shape)
        .overlay(shape.strokeBorder(tone.color.opacity(0.24), lineWidth: 1))
        .onAppear {
            if !reduceMotion { iconBounceCount += 1 }
        }
        .onChange(of: message) { _, _ in
            if !reduceMotion { iconBounceCount += 1 }
        }
    }
}
