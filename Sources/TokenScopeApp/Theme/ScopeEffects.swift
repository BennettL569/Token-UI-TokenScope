import SwiftUI

// MARK: - Motion Tokens

enum ScopeMotion {
    /// Strong ease-out (cubic-bezier 0.23, 1, 0.32, 1) for responsive UI feedback and entrances.
    static func easeOut(duration: Double = 0.18) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: duration)
    }

    /// Snappy, critically damped rolling transition for numeric figures.
    static let numeric: Animation = .snappy(duration: 0.28, extraBounce: 0)

    /// Pointer hover lift on metric cards (0.18s ease-out).
    static let hover: Animation = easeOut(duration: 0.18)

    /// Meter bar fill transition (critically damped, smooth and interruptible).
    static let meter: Animation = .smooth(duration: 0.34, extraBounce: 0)

    /// Sidebar section switch content transition (<= 0.25s).
    static let pageSwitch: Animation = easeOut(duration: 0.22)

    /// Inline notice / error banner slide-in.
    static let banner: Animation = easeOut(duration: 0.22)

    /// Trend chart bar grow-in (combined with <= 0.16s stagger, total <= 0.46s).
    static let chartBarGrow: Animation = easeOut(duration: 0.30)

    /// Trend chart in-place value update when the same buckets refresh.
    static let chartValueUpdate: Animation = easeOut(duration: 0.24)

    /// Trend chart hover readout & dimming.
    static let chartHover: Animation = easeOut(duration: 0.14)

    /// Reduced-motion fallback: brief opacity cross-fade only, zero spatial movement.
    static let reducedFade: Animation = .easeOut(duration: 0.15)
}

// MARK: - Numeric Roll Modifier

extension View {
    /// Applies a scoped numeric rolling transition when Reduce Motion is off.
    func numericRoll(value: Double, reduceMotion: Bool) -> some View {
        self
            .contentTransition(reduceMotion ? .identity : .numericText(value: value))
            .animation(reduceMotion ? nil : ScopeMotion.numeric, value: value)
    }
}

// MARK: - Full-Canvas Static Atmospheric Backdrop

/// Calm, static atmospheric backdrop behind the detail column so Liquid Glass cards have luminous,
/// harmonious color to refract without ever sacrificing text legibility or battery life.
/// - macOS 15+: static 3×3 `MeshGradient` in soft sky/indigo/mint/peach pastels (Light) or deep
///   midnight navy/indigo/ocean-teal/dusk-plum tones (Dark).
/// - macOS 14: matching soft base fill + layered static `RadialGradient`s.
/// - Reduce Transparency: plain `ScopePalette.canvasBackground`, zero gradient.
/// - Increase Contrast: softens the gradient toward the window canvas so contrast stays maximum.
struct PageBackdropWash: View {
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let meshPoints: [SIMD2<Float>] = [
        SIMD2<Float>(0.0, 0.0), SIMD2<Float>(0.48, 0.0), SIMD2<Float>(1.0, 0.0),
        SIMD2<Float>(0.0, 0.52), SIMD2<Float>(0.52, 0.46), SIMD2<Float>(1.0, 0.48),
        SIMD2<Float>(0.0, 1.0), SIMD2<Float>(0.50, 1.0), SIMD2<Float>(1.0, 1.0)
    ]

    private static let lightMeshColors: [Color] = [
        Color(red: 0.83, green: 0.92, blue: 1.00), // top-left: soft sky blue
        Color(red: 0.94, green: 0.96, blue: 1.00), // top-center: airy ice mist
        Color(red: 0.88, green: 0.88, blue: 1.00), // top-right: pastel lavender-indigo
        Color(red: 0.85, green: 0.96, blue: 0.96), // mid-left: gentle aqua-mint
        Color(red: 0.97, green: 0.98, blue: 1.00), // mid-center: luminous pearl near-white
        Color(red: 1.00, green: 0.92, blue: 0.93), // mid-right: delicate peach-blush
        Color(red: 0.87, green: 0.94, blue: 1.00), // bottom-left: mist cyan-blue
        Color(red: 0.92, green: 0.93, blue: 1.00), // bottom-center: soft periwinkle
        Color(red: 0.86, green: 0.96, blue: 0.95)  // bottom-right: calm seafoam-mint
    ]

    private static let darkMeshColors: [Color] = [
        Color(red: 0.05, green: 0.10, blue: 0.21), // top-left: deep midnight navy
        Color(red: 0.06, green: 0.08, blue: 0.14), // top-center: slate indigo
        Color(red: 0.12, green: 0.08, blue: 0.22), // top-right: deep royal indigo
        Color(red: 0.04, green: 0.13, blue: 0.18), // mid-left: deep ocean teal
        Color(red: 0.06, green: 0.07, blue: 0.10), // mid-center: calm obsidian blue
        Color(red: 0.13, green: 0.08, blue: 0.16), // mid-right: subtle dusk plum
        Color(red: 0.05, green: 0.11, blue: 0.17), // bottom-left: deep petrol blue
        Color(red: 0.07, green: 0.08, blue: 0.15), // bottom-center: midnight slate
        Color(red: 0.05, green: 0.13, blue: 0.16)  // bottom-right: deep abyss teal
    ]

    var body: some View {
        let isDark = theme.scheme == .dark

        Group {
            if reduceTransparency {
                ScopePalette.canvasBackground
            } else {
                ZStack {
                    if #available(macOS 15, *) {
                        MeshGradient(
                            width: 3,
                            height: 3,
                            points: Self.meshPoints,
                            colors: isDark ? Self.darkMeshColors : Self.lightMeshColors
                        )
                    } else {
                        macOS14Backdrop(isDark: isDark)
                    }

                    if theme.isHighContrast {
                        ScopePalette.canvasBackground.opacity(0.68)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func macOS14Backdrop(isDark: Bool) -> some View {
        ZStack {
            (isDark
                ? Color(red: 0.08, green: 0.09, blue: 0.13)
                : Color(red: 0.95, green: 0.97, blue: 0.99))

            RadialGradient(
                colors: [
                    Color(nsColor: .systemBlue).opacity(isDark ? 0.26 : 0.18),
                    .clear
                ],
                center: UnitPoint(x: 0.08, y: 0.06),
                startRadius: 20,
                endRadius: 560
            )
            RadialGradient(
                colors: [
                    Color(nsColor: .systemIndigo).opacity(isDark ? 0.24 : 0.15),
                    .clear
                ],
                center: UnitPoint(x: 0.92, y: 0.08),
                startRadius: 20,
                endRadius: 520
            )
            RadialGradient(
                colors: [
                    Color(nsColor: .systemCyan).opacity(isDark ? 0.20 : 0.15),
                    .clear
                ],
                center: UnitPoint(x: 0.12, y: 0.72),
                startRadius: 20,
                endRadius: 540
            )
            RadialGradient(
                colors: [
                    Color(nsColor: .systemPink).opacity(isDark ? 0.13 : 0.09),
                    .clear
                ],
                center: UnitPoint(x: 0.94, y: 0.52),
                startRadius: 20,
                endRadius: 440
            )
            RadialGradient(
                colors: [
                    Color(nsColor: .systemMint).opacity(isDark ? 0.18 : 0.13),
                    .clear
                ],
                center: UnitPoint(x: 0.85, y: 0.95),
                startRadius: 20,
                endRadius: 480
            )
        }
    }
}

extension View {
    /// Extends the static backdrop softly beneath the Liquid Glass sidebar on macOS 26+ when
    /// Reduce Transparency is off.
    @ViewBuilder
    func scopeBackgroundExtension(reduceTransparency: Bool) -> some View {
        if !reduceTransparency, #available(macOS 26, *) {
            self.backgroundExtensionEffect()
        } else {
            self
        }
    }
}

// MARK: - Liquid Glass Container & Button Styles

/// Groups neighboring glass surfaces inside `GlassEffectContainer(spacing:)` on macOS 26+ when
/// Reduce Transparency and Increase Contrast are off; passes content straight through otherwise.
struct ScopeGlassContainer<Content: View>: View {
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let spacing: CGFloat?
    let content: Content

    init(spacing: CGFloat? = ScopeMetrics.sectionSpacing, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if !reduceTransparency && !theme.isHighContrast, #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

extension View {
    /// Primary action button: Liquid Glass prominent on macOS 26+, bordered prominent on macOS 14–15.
    @ViewBuilder
    func scopePrimaryButtonStyle() -> some View {
        if #available(macOS 26, *) {
            self
                .buttonStyle(.glassProminent)
                .tint(ScopePalette.accent)
        } else {
            self
                .buttonStyle(.borderedProminent)
                .tint(ScopePalette.accent)
        }
    }

    /// Secondary action button: Liquid Glass on macOS 26+, bordered on macOS 14–15.
    @ViewBuilder
    func scopeSecondaryButtonStyle() -> some View {
        if #available(macOS 26, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }
}

// MARK: - Hover Readout Surface

/// The floating card a chart shows under the pointer: Liquid Glass on macOS 26+, regular material
/// with a hairline on macOS 14–15, opaque under Reduce Transparency or Increase Contrast.
private struct HoverReadoutSurface: ViewModifier {
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ScopeMetrics.popoverCornerRadius, style: .continuous)
        if reduceTransparency || theme.isHighContrast {
            content
                .background(theme.cardFill, in: shape)
                .overlay(shape.strokeBorder(theme.cardBorder, lineWidth: theme.isHighContrast ? 1.5 : 1))
                .shadow(color: Color.black.opacity(theme.scheme == .dark ? 0.35 : 0.12), radius: 10, x: 0, y: 4)
        } else if #available(macOS 26, *) {
            content
                .clipShape(shape)
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(theme.cardBorder, lineWidth: 1))
                .shadow(color: Color.black.opacity(theme.scheme == .dark ? 0.35 : 0.12), radius: 10, x: 0, y: 4)
        }
    }
}

extension View {
    /// Draws a chart's hover readout card behind this content (see `HoverReadoutSurface`).
    func scopeHoverReadoutSurface() -> some View {
        modifier(HoverReadoutSurface())
    }
}

// MARK: - Rotating Refresh / Sync Symbol

/// Spins an SF Symbol strictly while work is running and stops cleanly when it ends.
/// Uses `.symbolEffect(.rotate, isActive:)` on macOS 15+ and a timeline-driven rotation on
/// macOS 14, and stays static when Reduce Motion is enabled.
struct RotatingRefreshIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let systemName: String
    let isSpinning: Bool
    var completionPulse: Int = 0

    init(systemName: String = "arrow.clockwise", isSpinning: Bool, completionPulse: Int = 0) {
        self.systemName = systemName
        self.isSpinning = isSpinning
        self.completionPulse = completionPulse
    }

    var body: some View {
        if reduceMotion {
            Image(systemName: systemName)
        } else if #available(macOS 15, *) {
            Image(systemName: systemName)
                .symbolEffect(.rotate, isActive: isSpinning)
                .symbolEffect(.bounce, value: completionPulse)
        } else {
            // macOS 14 has no `.rotate` symbol effect. The angle comes from the clock rather than
            // from a repeating animation: SwiftUI runs a later animation of the same value
            // alongside a running one instead of replacing it, so that spin would never stop.
            TimelineView(.animation(paused: !isSpinning)) { context in
                Image(systemName: systemName)
                    .rotationEffect(.degrees(isSpinning ? Self.angle(at: context.date) : 0))
                    .symbolEffect(.bounce, value: completionPulse)
            }
        }
    }

    private static func angle(at date: Date) -> Double {
        let period = 0.9
        return date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 360
    }
}

// MARK: - Filter Bar Surface (Matches ScopeCard Liquid Glass)

/// Floating control surface for `RangeFilterBar`: matches `ScopeCard`'s Liquid Glass surface,
/// concentric corner radius, macOS 14–15 `.regularMaterial` fallback, and Reduce Transparency /
/// Increase Contrast accessibility states.
struct FilterBarSurface<Content: View>: View {
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = ScopeMetrics.filterBarPadding, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        ScopeCard(padding: padding) {
            content
        }
    }
}

// MARK: - Scoped Banner Reveal Container

/// Wraps a conditional notice or error banner so its slide/fade transition is strictly scoped to
/// `trigger` and never attaches an animation to surrounding dashboard cards or tables.
/// A `Group`, not a stack: when the banner is absent the slot contributes no view, so the
/// surrounding stack adds no spacing for it.
struct AnimatedBannerSlot<Trigger: Equatable, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trigger: Trigger
    let content: Content

    init(value trigger: Trigger, @ViewBuilder content: () -> Content) {
        self.trigger = trigger
        self.content = content()
    }

    var body: some View {
        Group {
            content
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
        }
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.banner, value: trigger)
    }
}

// MARK: - Grouped Form Helpers

/// Leading-aligned footnote / helper copy for grouped macOS forms so help text never aligns to
/// the trailing edge or wraps awkwardly.
struct FormFootnote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption.weight(.regular))
            .foregroundStyle(ScopePalette.secondaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textCase(nil)
            .padding(.top, 2)
    }
}

/// Places a screen's `PageHeader` (and any optional banner) inside the first `Section`'s header of
/// a `.formStyle(.grouped)` `Form`, so the title and every grouped section below share one aligned
/// scrolling column on every macOS release.
struct GroupedFormPageHeader<SectionHeader: View>: View {
    let title: String
    let subtitle: String
    let sectionHeader: SectionHeader

    init(
        title: String,
        subtitle: String,
        @ViewBuilder sectionHeader: () -> SectionHeader
    ) {
        self.title = title
        self.subtitle = subtitle
        self.sectionHeader = sectionHeader()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: title, subtitle: subtitle)
            sectionHeader
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textCase(nil)
        .padding(.bottom, 2)
    }
}
