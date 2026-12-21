import AppKit
import SwiftUI
import TokenScopeCore

// MARK: - Design Tokens

enum ScopeMetrics {
    /// Generous continuous corner radius tuned for macOS Liquid Glass cards.
    static let cornerRadius: CGFloat = 18
    /// Padding inside `RangeFilterBar`; matches concentric inner radius (`18 - 10 = 8`).
    static let filterBarPadding: CGFloat = 10
    /// Concentric inner radius for fields, code/log wells, and inset surfaces (`cornerRadius - filterBarPadding`).
    static let innerCornerRadius: CGFloat = 8
    /// Radius for standalone floating overlays and inline notice banners.
    static let popoverCornerRadius: CGFloat = 12
    static let cardPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 16
    static let pageHorizontalPadding: CGFloat = 24
    static let pageVerticalPadding: CGFloat = 20

    /// Computes a concentric corner radius for a nested view inside a padded container.
    static func concentricRadius(outer: CGFloat = cornerRadius, padding: CGFloat) -> CGFloat {
        max(6, outer - padding)
    }
}

enum ScopePalette {
    /// Adaptive dynamic neutral color for surface fills, hairline borders, and static backdrop stops.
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

    /// Adaptive tint derived from the user's System Settings accent color with appearance-tuned opacity.
    static func accentTint(lightAlpha: CGFloat, darkAlpha: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor.controlAccentColor.withAlphaComponent(isDark ? darkAlpha : lightAlpha)
        })
    }

    /// Derives a contrast-safe text color from a dynamic system `NSColor` by gently darkening it
    /// in Light Mode and brightening it in Dark Mode so colored text on Liquid Glass always stays
    /// >= 4.5:1 while still adapting to System Settings accent and appearance changes.
    static func accessibleText(
        from systemColor: NSColor,
        lightDarken: CGFloat,
        darkLighten: CGFloat
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let isHighContrast = appearance.bestMatch(from: [
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastAqua,
                .darkAqua,
                .aqua
            ]).map { $0 == .accessibilityHighContrastDarkAqua || $0 == .accessibilityHighContrastAqua } ?? false
            let base = systemColor.usingColorSpace(.sRGB) ?? systemColor
            if isDark {
                let fraction = min(1.0, darkLighten + (isHighContrast ? 0.12 : 0))
                return base.blended(withFraction: fraction, of: .white) ?? base
            } else {
                let fraction = min(1.0, lightDarken + (isHighContrast ? 0.12 : 0))
                return base.blended(withFraction: fraction, of: .black) ?? base
            }
        })
    }

    /// Follows the user's System Settings accent color (Apple blue by default), adaptive across
    /// Light Mode, Dark Mode, and Increase Contrast.
    static let accent = Color.accentColor

    /// High-legibility text variant derived from the System Settings accent color (>= 5.0:1 on
    /// Liquid Glass in both Light and Dark Mode).
    static let accentText = accessibleText(from: .controlAccentColor, lightDarken: 0.23, darkLighten: 0.36)

    /// High-legibility secondary label color tuned for Liquid Glass cards and translucent backdrops
    /// (>= 5.5:1 in Light Mode and >= 6.5:1 in Dark Mode; reinforced in Increase Contrast).
    static let secondaryText = Color(nsColor: NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [
            .accessibilityHighContrastDarkAqua,
            .accessibilityHighContrastAqua,
            .darkAqua,
            .aqua
        ])
        switch match {
        case .accessibilityHighContrastDarkAqua:
            return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.84)
        case .accessibilityHighContrastAqua:
            return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.80)
        case .darkAqua:
            return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.70)
        default:
            return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.64)
        }
    })

    /// Native macOS window canvas background; used directly when Reduce Transparency is enabled.
    static let canvasBackground = Color(nsColor: .windowBackgroundColor)

    /// Opaque card surface used when Reduce Transparency is enabled (no glass, no material).
    static let cardFillOpaque = adaptive(
        light: (1.0, 1.0, 1.0, 1.0),
        dark: (0.16, 0.16, 0.18, 1.0)
    )

    /// Higher-contrast opaque card surface when Increase Contrast is enabled.
    static let cardFillHighContrast = adaptive(
        light: (1.0, 1.0, 1.0, 1.0),
        dark: (0.15, 0.15, 0.17, 1.0)
    )

    /// Recessed subtle track fill for progress meters and idle status pills on glass/materials.
    static let insetFill = adaptive(
        light: (0.0, 0.0, 0.0, 0.06),
        dark: (1.0, 1.0, 1.0, 0.10)
    )

    /// Translucent recessed fill for the search input well inside the Liquid Glass filter bar.
    static let searchFieldFill = adaptive(
        light: (1.0, 1.0, 1.0, 0.62),
        dark: (1.0, 1.0, 1.0, 0.08)
    )

    /// Quiet hairline card border for macOS 14/15 frosted surfaces and Reduce Transparency cards.
    static let cardBorder = adaptive(
        light: (0.0, 0.0, 0.0, 0.11),
        dark: (1.0, 1.0, 1.0, 0.14)
    )

    /// Accent-tinted border used when hovering an interactive card on macOS 14/15 or Reduce Transparency.
    static let cardHoverBorder = accentTint(lightAlpha: 0.36, darkAlpha: 0.44)

    /// Soft top-edge highlight inside interactive frosted cards on macOS 14/15.
    static let cardSpecularHighlight = adaptive(
        light: (1.0, 1.0, 1.0, 0.78),
        dark: (1.0, 1.0, 1.0, 0.16)
    )

    /// Subtle accent hover wash for secondary ledger cells.
    static let cellHoverFill = accentTint(lightAlpha: 0.06, darkAlpha: 0.11)

    /// Subtle tint applied sparingly to a single primary glass focal card (Today Tokens).
    static let heroGlassTint = accentTint(lightAlpha: 0.07, darkAlpha: 0.11)

    /// Reinforced border for Increase Contrast accessibility mode.
    static let cardBorderHighContrast = adaptive(
        light: (0.0, 0.0, 0.0, 0.34),
        dark: (1.0, 1.0, 1.0, 0.36)
    )

    static let separator = Color(nsColor: .separatorColor)

    // Harmonious 3-series Apple system chart palette (distinct hue + lightness, colorblind-safe):
    // Cache = bright sky cyan (dominant base), Input = deep indigo, Output = warm orange.
    static let chartCache = Color(nsColor: .systemCyan)
    static let chartInput = Color(nsColor: .systemIndigo)
    static let chartOutput = Color(nsColor: .systemOrange)

    // Semantic status & budget level colors (system-adaptive for Light, Dark, and Increase Contrast).
    static let statusSuccess = Color(nsColor: .systemGreen)
    static let statusWarning = Color(nsColor: .systemOrange)
    static let statusDanger = Color(nsColor: .systemRed)

    // Contrast-verified text variants of semantic status colors (>= 4.6:1 on glass in Light & Dark).
    static let statusSuccessText = accessibleText(from: .systemGreen, lightDarken: 0.36, darkLighten: 0.16)
    static let statusWarningText = accessibleText(from: .systemOrange, lightDarken: 0.38, darkLighten: 0.18)
    static let statusDangerText = accessibleText(from: .systemRed, lightDarken: 0.28, darkLighten: 0.28)
}

// MARK: - Per-Tool Palette (Data Encoding Only)

extension ToolKind {
    /// Thirteen distinct Apple system colors, adapting automatically to Light Mode, Dark Mode,
    /// and Increase Contrast, with natural brand affinity where helpful. Strix has the last one,
    /// gray: the system has no other hue left.
    var displayColor: Color {
        switch self {
        case .claudeCode:
            return Color(nsColor: .systemOrange)
        case .codeX:
            return Color(nsColor: .systemGreen)
        case .hermes:
            return Color(nsColor: .systemPurple)
        case .openClaw:
            return Color(nsColor: .systemRed)
        case .openCode:
            return Color(nsColor: .systemMint)
        case .qoder:
            return Color(nsColor: .systemBrown)
        case .zCode:
            return Color(nsColor: .systemYellow)
        case .deepSeekHarness:
            return Color(nsColor: .systemBlue)
        case .antigravity:
            return Color(nsColor: .systemCyan)
        case .miniMaxCode:
            return Color(nsColor: .systemPink)
        case .kimiCode:
            return Color(nsColor: .systemIndigo)
        case .pi:
            return Color(nsColor: .systemTeal)
        case .strix:
            return Color(nsColor: .systemGray)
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
    var cardFill: Color { isHighContrast ? ScopePalette.cardFillHighContrast : ScopePalette.cardFillOpaque }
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

/// Modern macOS card surface:
/// - macOS 26+: real Apple Liquid Glass (`.regular`, or `.regular.interactive()` when `interactive`
///   is true), letting the system supply specular rims and pointer response.
/// - macOS 14–15: matching continuous-corner `.regularMaterial` with a hairline border and subtle
///   hover lift on interactive cards.
/// - Reduce Transparency / Increase Contrast: opaque card fill with clear hairline/reinforced border,
///   no glass and no material.
struct ScopeCard<Content: View>: View {
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovered = false
    let padding: CGFloat
    let interactive: Bool
    let glassTint: Color?
    let cornerRadius: CGFloat
    let content: Content

    init(
        padding: CGFloat = ScopeMetrics.cardPadding,
        interactive: Bool = false,
        glassTint: Color? = nil,
        cornerRadius: CGFloat = ScopeMetrics.cornerRadius,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.interactive = interactive
        self.glassTint = glassTint
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let hoverActive = interactive && isHovered
        let isDark = theme.scheme == .dark

        if reduceTransparency || theme.isHighContrast {
            content
                .padding(padding)
                .background(theme.cardFill, in: shape)
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(
                        hoverActive ? theme.cardHoverBorder : theme.cardBorder,
                        lineWidth: theme.isHighContrast ? 1.5 : 1
                    )
                )
                .modifier(HoverLift(isEnabled: interactive, isHovered: $isHovered, isDark: isDark, reduceMotion: reduceMotion))
        } else if #available(macOS 26, *) {
            let baseGlass: Glass = interactive ? .regular.interactive() : .regular
            let resolvedGlass: Glass = glassTint.map { baseGlass.tint($0) } ?? baseGlass

            content
                .padding(padding)
                .clipShape(shape)
                .glassEffect(resolvedGlass, in: shape)
        } else {
            content
                .padding(padding)
                .background {
                    ZStack {
                        shape.fill(.regularMaterial)
                        if let glassTint {
                            shape.fill(glassTint.opacity(0.65))
                        }
                    }
                }
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(
                        hoverActive ? theme.cardHoverBorder : theme.cardBorder,
                        lineWidth: 1
                    )
                )
                .overlay {
                    if interactive {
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
}

/// The pointer lift of an interactive card on macOS 14/15 and Reduce Transparency. On macOS 26+,
/// Liquid Glass `.interactive()` provides the native pointer response. Cards that aren't
/// interactive — among them the ones that hold tables of up to 2,000 rows — get no shadow,
/// transform or hover tracking at all.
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
                    .foregroundStyle(ScopePalette.secondaryText)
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
                            colors: [tint.opacity(0.84), tint],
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
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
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
        let shape = RoundedRectangle(cornerRadius: ScopeMetrics.popoverCornerRadius, style: .continuous)
        let isDark = theme.scheme == .dark
        let row = HStack(alignment: .top, spacing: 10) {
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
                    .foregroundStyle(ScopePalette.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)

        Group {
            if reduceTransparency || theme.isHighContrast {
                row
                    .background(theme.cardFill, in: shape)
                    .overlay(shape.fill(tone.color.opacity(isDark ? 0.14 : 0.08)))
                    .overlay(shape.strokeBorder(tone.color.opacity(theme.isHighContrast ? 0.55 : 0.30), lineWidth: theme.isHighContrast ? 1.5 : 1))
            } else if #available(macOS 26, *) {
                row
                    .clipShape(shape)
                    .glassEffect(.regular.tint(tone.color.opacity(isDark ? 0.16 : 0.10)), in: shape)
            } else {
                row
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.fill(tone.color.opacity(isDark ? 0.14 : 0.08)))
                    .overlay(shape.strokeBorder(tone.color.opacity(0.28), lineWidth: 1))
            }
        }
        .onAppear {
            if !reduceMotion { iconBounceCount += 1 }
        }
        .onChange(of: message) { _, _ in
            if !reduceMotion { iconBounceCount += 1 }
        }
    }
}
