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

// MARK: - Top-of-Page Atmospheric Gradient Wash

/// A very soft, static accent-tinted wash behind the top edge of the detail pane.
/// Uses `MeshGradient` on macOS 15+ and a plain radial/linear gradient fallback on macOS 14.
/// Adapts opacity for Light Mode, Dark Mode, and Increase Contrast.
struct PageBackdropWash: View {
    @Environment(\.scopeTheme) private var theme

    var body: some View {
        let isDark = theme.scheme == .dark
        let scale: Double = theme.isHighContrast ? 0.35 : 1.0
        let primaryOpacity = (isDark ? 0.14 : 0.075) * scale
        let secondaryOpacity = (isDark ? 0.095 : 0.05) * scale
        let midOpacity = (isDark ? 0.05 : 0.025) * scale

        Group {
            if #available(macOS 15, *) {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        SIMD2<Float>(0.0, 0.0), SIMD2<Float>(0.48, 0.0), SIMD2<Float>(1.0, 0.0),
                        SIMD2<Float>(0.0, 0.48), SIMD2<Float>(0.52, 0.42), SIMD2<Float>(1.0, 0.5),
                        SIMD2<Float>(0.0, 1.0), SIMD2<Float>(0.5, 1.0), SIMD2<Float>(1.0, 1.0)
                    ],
                    colors: [
                        ScopePalette.accent.opacity(primaryOpacity),
                        ScopePalette.accent.opacity(midOpacity),
                        ScopePalette.chartCache.opacity(secondaryOpacity),
                        ScopePalette.accent.opacity(midOpacity * 0.6),
                        ScopePalette.chartCache.opacity(midOpacity * 0.5),
                        .clear,
                        .clear,
                        .clear,
                        .clear
                    ]
                )
            } else {
                ZStack {
                    RadialGradient(
                        colors: [ScopePalette.accent.opacity(primaryOpacity), .clear],
                        center: UnitPoint(x: 0.12, y: 0.0),
                        startRadius: 12,
                        endRadius: 460
                    )
                    RadialGradient(
                        colors: [ScopePalette.chartCache.opacity(secondaryOpacity), .clear],
                        center: UnitPoint(x: 0.88, y: 0.0),
                        startRadius: 12,
                        endRadius: 380
                    )
                }
            }
        }
        .frame(height: 240)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .white, location: 0.0),
                    .init(color: .white.opacity(0.6), location: 0.45),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 240)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        )
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

// MARK: - Filter Bar Surface (Liquid Glass on macOS 26+)

/// Floating control surface for `RangeFilterBar`: adopts native Liquid Glass (`.glassEffect`)
/// on macOS 26+ while keeping the crisp `ScopeCard` surface as the macOS 14–15 fallback.
struct FilterBarSurface<Content: View>: View {
    @Environment(\.scopeTheme) private var theme
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ScopeMetrics.cornerRadius, style: .continuous)
        if #available(macOS 26, *) {
            content
                .padding(padding)
                .glassEffect(.regular, in: shape)
        } else {
            content
                .padding(padding)
                .background(theme.cardFill, in: shape)
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(theme.cardBorder, lineWidth: theme.isHighContrast ? 1.5 : 1)
                )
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
            .foregroundStyle(.secondary)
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
