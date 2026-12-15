import Charts
import SwiftUI
import TokenScopeCore

/// Model statistics: how much each model was used in the selected range, as a share chart (one
/// slice per model, each slice's tools on hover) and a list of every model with its tools.
struct ModelStatsView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @AppStorage("TokenScopeModelShareMetric") private var metric: UsageShareMetric = .tokens
    /// The slice under the pointer, in the chart, its legend or the list; nil when none.
    @State private var highlightedSliceID: String?

    var body: some View {
        let groups = store.dashboardSnapshot.modelGroups
        let slices = ModelShare.slices(groups, metric: metric, maxSlices: ModelSharePalette.maxSlices)
        let total = slices.reduce(0) { $0 + $1.value }

        ScrollView {
            VStack(alignment: .leading, spacing: ScopeMetrics.sectionSpacing) {
                PageHeader(
                    title: lang.select("Models", "模型统计"),
                    subtitle: lang.select(
                        "Usage per model in the selected range, and each tool's share of it",
                        "所选范围内每个模型的用量，以及各工具调用它的占比"
                    )
                ) {
                    Picker(lang.select("Measure", "统计口径"), selection: $metric) {
                        ForEach(UsageShareMetric.allCases) { item in
                            Text(item.displayName(lang)).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityLabel(lang.select("Measure", "统计口径"))
                }

                RangeFilterBar()

                if groups.isEmpty {
                    emptyState
                } else {
                    ScopeGlassContainer(spacing: 12) {
                        VStack(alignment: .leading, spacing: ScopeMetrics.sectionSpacing) {
                            ModelShareCard(
                                slices: slices,
                                metric: metric,
                                total: total,
                                modelCount: groups.count,
                                highlightedSliceID: $highlightedSliceID
                            )
                            ModelDetailCard(
                                models: ModelShare.ranked(groups, by: metric),
                                slices: slices,
                                metric: metric,
                                total: total,
                                highlightedSliceID: $highlightedSliceID
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, ScopeMetrics.pageHorizontalPadding)
            .padding(.vertical, ScopeMetrics.pageVerticalPadding)
        }
        .scrollIndicators(.automatic)
        .onChange(of: metric) { _, _ in highlightedSliceID = nil }
        // A refresh, filter or search can drop the highlighted slice (or fold its model into Other)
        // while the pointer rests: forget it rather than dim every slice for an id nothing has.
        .onChange(of: slices.map(\.id)) { _, ids in
            if let id = highlightedSliceID, !ids.contains(id) { highlightedSliceID = nil }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        ScopeCard {
            if let summary = store.activeFilterSummary(lang) {
                ContentUnavailableView {
                    Label(
                        lang.select("No models match the current filter", "没有符合当前筛选的模型用量"),
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                } description: {
                    Text(summary)
                } actions: {
                    Button(lang.select("Clear filter", "清除筛选")) { store.clearSearchAndToolFilter() }
                        .scopePrimaryButtonStyle()
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                ContentUnavailableView(
                    lang.select("No model usage in this range", "该时间范围内暂无模型用量"),
                    systemImage: "chart.pie",
                    description: Text(lang.select(
                        "Choose another range, or refresh the data sources",
                        "换一个时间范围，或刷新数据源"
                    ))
                )
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
    }
}

// MARK: - Palette & formatting

/// The share chart's colors, by slice position. Apple system colors in an order checked with the
/// palette validator (OKLab ΔE, protan / deutan simulation, light and dark appearance): every pair
/// of neighbouring slices, including the last and the first and the gray "Other", stays ≥ 10 apart
/// for colour-blind readers, except that yellow, used only when exactly six models have a value,
/// sits next to green at 7.7 (separated by the slice gap, and named in the legend). Red is left
/// out: it reads as an alert. Colors follow slice position, so neighbours always differ; the legend
/// and the list carry the names.
enum ModelSharePalette {
    static let maxSlices = 6
    private static let colors: [Color] = [
        Color(nsColor: .systemBlue),
        Color(nsColor: .systemOrange),
        Color(nsColor: .systemPink),
        Color(nsColor: .systemTeal),
        Color(nsColor: .systemGreen),
        Color(nsColor: .systemYellow)
    ]
    static let other = Color(nsColor: .systemGray)

    static func color(at index: Int, isOther: Bool) -> Color {
        isOther ? other : colors[index % colors.count]
    }
}

extension UsageShareMetric {
    func displayName(_ lang: AppLanguage) -> String {
        switch self {
        case .tokens: return "Tokens"
        case .cost: return lang.select("Cost", "费用")
        case .requests: return lang.select("Requests", "请求数")
        }
    }
}

@MainActor
enum ModelStatsFormat {
    /// A share: one decimal, and "<0.1%" / ">99.9%" rather than a misleading "0%" / "100%" when a
    /// sliver is left over.
    static func share(_ fraction: Double) -> String {
        if fraction > 0, fraction < 0.001 { return "<0.1%" }
        if fraction < 1, fraction > 0.999 { return ">99.9%" }
        return ScopeFormat.percent(fraction)
    }

    /// `value` in `metric`, exact (`16,011,687,776`, `$1234.5678`) or compact (`16B`, `$1.2K`).
    static func value(_ usage: AggregatedUsage, _ metric: UsageShareMetric, compact: Bool) -> String {
        switch metric {
        case .tokens:
            return compact ? ScopeFormat.compactTokens(usage.totalTokens) : ScopeFormat.tokens(usage.totalTokens)
        case .cost:
            return compact ? compactCurrency(NSDecimalNumber(decimal: usage.estimatedCost).doubleValue) : DecimalFormatting.currency(usage.estimatedCost)
        case .requests:
            return ScopeFormat.tokens(usage.requestCount)
        }
    }

    /// A total in `metric`, compact, for the middle of the chart.
    static func total(_ value: Double, _ metric: UsageShareMetric) -> String {
        switch metric {
        case .tokens: return ScopeFormat.compactTokens(Int(value.rounded()))
        case .cost: return compactCurrency(value)
        case .requests: return ScopeFormat.tokens(Int(value.rounded()))
        }
    }

    /// `$1.2M`, `$456K`, `$9.9K`, `$12.34`, `$0.0042`. Each band starts where the one below would round
    /// up into it (never `$10.0K` or `$1000K`), and amounts under a dollar keep four decimals, like
    /// `DecimalFormatting.currency`, so a cheap model isn't shown as `$0.00`.
    static func compactCurrency(_ value: Double) -> String {
        let magnitude = abs(value)
        if magnitude >= 999_500 { return String(format: "$%.1fM", value / 1_000_000) }
        if magnitude >= 9_950 { return String(format: "$%.0fK", value / 1_000) }
        if magnitude >= 999.995 { return String(format: "$%.1fK", value / 1_000) }
        if magnitude >= 1 { return String(format: "$%.2f", value) }
        if magnitude > 0, magnitude < 0.0001 { return "<$0.0001" }
        return String(format: "$%.4f", value)
    }

    static func requests(_ count: Int, _ lang: AppLanguage) -> String {
        lang.select(count == 1 ? "1 request" : "\(ScopeFormat.tokens(count)) requests", "\(ScopeFormat.tokens(count)) 次请求")
    }

    static func sliceName(_ slice: ModelShareSlice, _ lang: AppLanguage) -> String {
        guard slice.isOther else { return slice.id }
        return lang.select("Other (\(slice.models.count) models)", "其他（\(slice.models.count) 个模型）")
    }
}

// MARK: - Share chart card

private struct ModelShareCard: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let slices: [ModelShareSlice]
    let metric: UsageShareMetric
    let total: Double
    let modelCount: Int
    @Binding var highlightedSliceID: String?

    /// The pointer over the chart's ring, in `Self.space`; nil when it isn't over a slice.
    @State private var pointer: CGPoint?
    @State private var readoutSize = CGSize(width: Self.readoutWidth, height: 160)
    /// The chart's frame in `Self.space`, so the readout can sit beside it.
    @State private var donutFrame: CGRect = .zero

    private static let space = "ModelShareCard"
    private static let chartSide: CGFloat = 248
    /// The chart row is taller than the chart, so the tallest readout (the merged slice's) fits.
    private static let rowHeight: CGFloat = 288
    private static let innerRatio: CGFloat = 0.6
    private static let readoutWidth: CGFloat = 264

    private var highlightedSlice: ModelShareSlice? {
        highlightedSliceID.flatMap { id in slices.first { $0.id == id } }
    }

    /// The highlighted slice's id, only while that slice exists.
    private var activeSliceID: String? {
        highlightedSlice?.id
    }

    /// The pointer is over a slice, so the readout is up.
    private var isReadoutShown: Bool {
        pointer != nil && highlightedSlice != nil
    }

    var body: some View {
        ScopeCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(lang.select("Model Share", "模型占比"))
                        .font(.headline)
                    Spacer(minLength: 8)
                    if !slices.isEmpty {
                        Text(lang.select("Hover a slice for each tool's share", "悬停扇区查看各工具占比"))
                            .font(.caption)
                            .foregroundStyle(ScopePalette.secondaryText)
                    }
                }

                if slices.isEmpty {
                    noValueState
                } else {
                    chartRow
                }
            }
        }
        .onChange(of: slices.map(\.id)) { _, _ in
            // The slice under a resting pointer may have moved; the next pointer move finds it again.
            if pointer != nil {
                pointer = nil
                highlightedSliceID = nil
            }
        }
    }

    /// Models in range, none with a value in the metric (free or local models by cost, say).
    private var noValueState: some View {
        ContentUnavailableView(
            metric == .cost
                ? lang.select("No cost recorded for these models", "这些模型没有记录费用")
                : lang.select("No usage in this measure", "该统计口径下没有用量"),
            systemImage: "chart.pie",
            description: Text(lang.select("Choose another measure above", "可在上方换一个统计口径"))
        )
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private var chartRow: some View {
        HStack(alignment: .center, spacing: 40) {
            Spacer(minLength: 0)
            donut
                .frame(width: Self.chartSide, height: Self.chartSide)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { donutFrame = $0 }
                .zIndex(1)
            legend
                .frame(minWidth: 280, maxWidth: 420, alignment: .leading)
                // The readout takes the legend's place while it is up: it repeats the
                // hovered row, and the rows around it would show through its glass.
                .opacity(isReadoutShown ? 0 : 1)
                .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.chartHover, value: isReadoutShown)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
        .coordinateSpace(name: Self.space)
        .overlay(alignment: .topLeading) { readoutLayer }
    }

    // MARK: Donut

    private var donut: some View {
        Chart(Array(slices.enumerated()), id: \.element.id) { index, slice in
            let isHighlighted = activeSliceID == slice.id
            SectorMark(
                angle: .value(lang.select("Share", "占比"), slice.value),
                innerRadius: .ratio(Self.innerRatio),
                outerRadius: .ratio(isHighlighted ? 1 : 0.94),
                angularInset: 1.5
            )
            .cornerRadius(4)
            .foregroundStyle(ModelSharePalette.color(at: index, isOther: slice.isOther))
            .opacity(activeSliceID == nil || isHighlighted ? 1 : 0.42)
            .accessibilityLabel(Text(ModelStatsFormat.sliceName(slice, lang)))
            .accessibilityValue(Text("\(ModelStatsFormat.value(slice.usage, metric, compact: false)), \(ModelStatsFormat.share(slice.fraction))"))
        }
        .chartLegend(.hidden)
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame {
                    let frame = geometry[plotFrame]
                    centerLabel
                        .frame(width: min(frame.width, frame.height) * Self.innerRatio * 0.8)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover(coordinateSpace: .named(Self.space)) { phase in
                        switch phase {
                        case .active(let location):
                            let origin = geometry.frame(in: .named(Self.space)).origin
                            let local = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
                            let plot = proxy.plotFrame.map { geometry[$0] } ?? CGRect(origin: .zero, size: geometry.size)
                            let outer = Double(min(plot.width, plot.height) / 2)
                            let hit = ModelShare.slice(
                                at: local,
                                center: CGPoint(x: plot.midX, y: plot.midY),
                                innerRadius: outer * Double(Self.innerRatio),
                                outerRadius: outer,
                                in: slices
                            )
                            pointer = hit == nil ? nil : location
                            if highlightedSliceID != hit?.id { highlightedSliceID = hit?.id }
                        case .ended:
                            if pointer != nil {
                                pointer = nil
                                highlightedSliceID = nil
                            }
                        }
                    }
            }
        }
        // Nothing in the chart animates, not even an animation inherited from the change that caused
        // the update: Swift Charts traps (EXC_BREAKPOINT in its canvas renderer) when a SectorMark
        // animation is interrupted, which a pointer moving across slices or a range switch followed
        // by a hover does (reproduced on macOS 27.2). The highlight switches at once.
        .transaction { $0.animation = nil }
        .accessibilityLabel(lang.select("Model share chart", "模型占比图"))
    }

    @ViewBuilder
    private var centerLabel: some View {
        VStack(spacing: 2) {
            if let slice = highlightedSlice {
                Text(ModelStatsFormat.sliceName(slice, lang))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ScopePalette.secondaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(ModelStatsFormat.share(slice.fraction))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                Text(ModelStatsFormat.value(slice.usage, metric, compact: true))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(ScopePalette.secondaryText)
            } else {
                Text(lang.select("Total", "合计"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ScopePalette.secondaryText)
                Text(ModelStatsFormat.total(total, metric))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.7)
                Text(lang.select(modelCount == 1 ? "1 model" : "\(modelCount) models", "\(modelCount) 个模型"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(ScopePalette.secondaryText)
            }
        }
        .multilineTextAlignment(.center)
        .lineLimit(1)
        .allowsHitTesting(false)
    }

    // MARK: Legend

    private var legend: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                ModelShareLegendRow(
                    name: ModelStatsFormat.sliceName(slice, lang),
                    color: ModelSharePalette.color(at: index, isOther: slice.isOther),
                    value: ModelStatsFormat.value(slice.usage, metric, compact: true),
                    share: ModelStatsFormat.share(slice.fraction),
                    isHighlighted: activeSliceID == slice.id
                ) { hovering in
                    if hovering {
                        highlightedSliceID = slice.id
                    } else if highlightedSliceID == slice.id {
                        highlightedSliceID = nil
                    }
                }
            }
        }
    }

    // MARK: Readout

    /// The hovered slice's figures, level with the pointer, beside the chart (over the legend, which
    /// repeats them) so neither the slice nor the chart's middle is covered; beside the pointer when
    /// the row is too narrow. Kept inside the chart row, so the card never clips it.
    private var readoutLayer: some View {
        GeometryReader { geometry in
            if let pointer, let slice = highlightedSlice {
                let size = readoutSize
                let gap: CGFloat = 16
                let besideChart = donutFrame.maxX + gap
                let rawX = besideChart + size.width <= geometry.size.width
                    ? besideChart
                    : (pointer.x + gap + size.width <= geometry.size.width ? pointer.x + gap : pointer.x - gap - size.width)
                let x = min(max(rawX, 0), max(0, geometry.size.width - size.width))
                let y = min(max(pointer.y - size.height / 2, 0), max(0, geometry.size.height - size.height))

                ModelShareReadout(
                    slice: slice,
                    color: ModelSharePalette.color(at: slices.firstIndex { $0.id == slice.id } ?? 0, isOther: slice.isOther),
                    metric: metric
                )
                .frame(width: Self.readoutWidth)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { readoutSize = $0 }
                .offset(x: x, y: y)
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.chartHover, value: highlightedSliceID)
    }
}

private struct ModelShareLegendRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    let color: Color
    let value: String
    let share: String
    let isHighlighted: Bool
    let onHover: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(name)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(value)
                .font(.callout.monospacedDigit())
                .foregroundStyle(ScopePalette.secondaryText)
                .lineLimit(1)
            Text(share)
                .font(.callout.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .frame(width: 54, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            isHighlighted ? ScopePalette.cellHoverFill : Color.clear,
            in: RoundedRectangle(cornerRadius: ScopeMetrics.innerCornerRadius, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover(perform: onHover)
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.hover, value: isHighlighted)
        .accessibilityElement(children: .combine)
    }
}

/// The hovered slice: its exact figures, its share, and each tool's part of it.
private struct ModelShareReadout: View {
    @Environment(\.appLanguage) private var lang
    let slice: ModelShareSlice
    let color: Color
    let metric: UsageShareMetric

    private static let maxToolRows = 4
    private static let maxModelRows = 3

    var body: some View {
        let shares = ModelShare.toolShares(slice.tools, metric: metric)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(ModelStatsFormat.sliceName(slice, lang))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text(ModelStatsFormat.share(slice.fraction))
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(.primary)

            VStack(alignment: .leading, spacing: 2) {
                Text(primaryFigure)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                Text(secondaryFigures)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(ScopePalette.secondaryText)
            }
            .lineLimit(1)

            if slice.isOther {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(slice.models.prefix(Self.maxModelRows)) { model in
                        HStack(spacing: 6) {
                            Text(model.model)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text(ModelStatsFormat.value(model.usage, metric, compact: true))
                                .monospacedDigit()
                                .foregroundStyle(ScopePalette.secondaryText)
                        }
                    }
                    if slice.models.count > Self.maxModelRows {
                        Text(lang.select("and \(slice.models.count - Self.maxModelRows) more", "等另外 \(slice.models.count - Self.maxModelRows) 个"))
                            .foregroundStyle(ScopePalette.secondaryText)
                    }
                }
                .font(.caption2)
            }

            Divider()

            Text(lang.select("By tool (\(metric.displayName(lang)))", "各工具占比（\(metric.displayName(lang))）"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(ScopePalette.secondaryText)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(shares.prefix(Self.maxToolRows)) { share in
                    toolRow(share)
                }
                if shares.count > Self.maxToolRows {
                    Text(lang.select("and \(shares.count - Self.maxToolRows) more tools", "另有 \(shares.count - Self.maxToolRows) 个工具"))
                        .font(.caption2)
                        .foregroundStyle(ScopePalette.secondaryText)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .scopeHoverReadoutSurface()
    }

    /// The slice's exact value in the metric: `3,047,501,053 tokens`, `$2830.9083`, `21,107 requests`.
    private var primaryFigure: String {
        switch metric {
        case .tokens: return "\(ScopeFormat.tokens(slice.usage.totalTokens)) tokens"
        case .cost: return DecimalFormatting.currency(slice.usage.estimatedCost)
        case .requests: return ModelStatsFormat.requests(slice.usage.requestCount, lang)
        }
    }

    /// The other two measures.
    private var secondaryFigures: String {
        let tokens = "\(ScopeFormat.tokens(slice.usage.totalTokens)) tokens"
        let cost = DecimalFormatting.currency(slice.usage.estimatedCost)
        let requests = ModelStatsFormat.requests(slice.usage.requestCount, lang)
        switch metric {
        case .tokens: return "\(cost) · \(requests)"
        case .cost: return "\(tokens) · \(requests)"
        case .requests: return "\(tokens) · \(cost)"
        }
    }

    private func toolRow(_ share: ToolUsageShare) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(share.tool.displayColor)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(share.tool.rawValue)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            ShareBar(fraction: share.fraction, tint: share.tool.displayColor)
                .frame(width: 44)
            Text(ModelStatsFormat.value(share.usage, metric, compact: true))
                .monospacedDigit()
                .foregroundStyle(ScopePalette.secondaryText)
                .frame(minWidth: 40, alignment: .trailing)
            Text(ModelStatsFormat.share(share.fraction))
                .monospacedDigit()
                .fontWeight(.medium)
                .foregroundStyle(.primary)
                .frame(width: 44, alignment: .trailing)
        }
        .font(.caption2)
    }
}

/// A static thin bar: `fraction` of the width in `tint` on the inset track. Unlike `ThinMeterBar`
/// it doesn't animate, so it suits a readout that is redrawn under a moving pointer.
private struct ShareBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(ScopePalette.insetFill)
                Capsule()
                    .fill(tint)
                    .frame(width: fraction > 0 ? max(3, proxy.size.width * min(fraction, 1)) : 0)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

// MARK: - Detail list

private enum ModelColumns {
    static let tokens: CGFloat = 104
    static let share: CGFloat = 52
    static let part: CGFloat = 50
    static let requests: CGFloat = 58
    static let cost: CGFloat = 86
    static let disclosure: CGFloat = 10
    static let swatch: CGFloat = 10
    static let spacing: CGFloat = 10
}

private struct ModelDetailCard: View {
    @Environment(\.appLanguage) private var lang
    let models: [ModelUsageBreakdown]
    let slices: [ModelShareSlice]
    let metric: UsageShareMetric
    let total: Double
    @Binding var highlightedSliceID: String?

    @State private var expanded: Set<String> = []
    @State private var hoveredModel: String?

    var body: some View {
        let sliceIndexByModel = Self.sliceIndexByModel(slices)

        ScopeCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(lang.select("Model Details", "模型明细"))
                        .font(.headline)
                    Spacer(minLength: 8)
                    Text(lang.select(models.count == 1 ? "1 model" : "\(models.count) models", "共 \(models.count) 个模型"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(ScopePalette.secondaryText)
                }
                .padding(.horizontal, ScopeMetrics.cardPadding)
                .padding(.vertical, 12)

                Divider()

                columnHeader
                    .padding(.horizontal, ScopeMetrics.cardPadding)
                    .padding(.vertical, 8)

                Divider()

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(models.enumerated()), id: \.element.id) { offset, model in
                        let sliceIndex = sliceIndexByModel[model.model]
                        let sliceID = sliceIndex.map { slices[$0].id }
                        ModelDetailRow(
                            model: model,
                            metric: metric,
                            share: total > 0 ? metric.value(of: model.usage) / total : nil,
                            swatch: sliceIndex.map { ModelSharePalette.color(at: $0, isOther: slices[$0].isOther) },
                            isHighlighted: hoveredModel == model.model || (hoveredModel == nil && sliceID != nil && sliceID == highlightedSliceID),
                            isExpanded: expanded.contains(model.model),
                            onToggle: {
                                if expanded.contains(model.model) {
                                    expanded.remove(model.model)
                                } else {
                                    expanded.insert(model.model)
                                }
                            },
                            onHover: { hovering in
                                if hovering {
                                    hoveredModel = model.model
                                } else if hoveredModel == model.model {
                                    hoveredModel = nil
                                }
                            }
                        )
                        if offset < models.count - 1 {
                            Divider()
                                .padding(.leading, ScopeMetrics.cardPadding)
                        }
                    }
                }
            }
        }
        .onChange(of: hoveredModel) { _, model in
            let id = model.flatMap { sliceIndexByModel[$0] }.map { slices[$0].id }
            if highlightedSliceID != id { highlightedSliceID = id }
        }
        .onChange(of: models.map(\.model)) { _, names in
            if let hovered = hoveredModel, !names.contains(hovered) { hoveredModel = nil }
        }
    }

    /// Each model's slice: its own, or the merged one. Models with no value in the metric have none.
    private static func sliceIndexByModel(_ slices: [ModelShareSlice]) -> [String: Int] {
        var result: [String: Int] = [:]
        for (index, slice) in slices.enumerated() {
            for model in slice.models {
                result[model.model] = index
            }
        }
        return result
    }

    private var columnHeader: some View {
        HStack(spacing: ModelColumns.spacing) {
            Color.clear.frame(width: ModelColumns.disclosure + ModelColumns.spacing + ModelColumns.swatch, height: 1)
            Text(lang.select("Model · Tools", "模型 · 工具"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Tokens")
                .frame(width: ModelColumns.tokens, alignment: .trailing)
            Text(lang.select("Share", "占比"))
                .frame(width: ModelColumns.share, alignment: .trailing)
                .help(lang.select("Share of the total, in \(metric.displayName(lang))", "占合计的比例（按\(metric.displayName(lang))）"))
            Text(lang.select("Input", "输入"))
                .frame(width: ModelColumns.part, alignment: .trailing)
            Text(lang.select("Output", "输出"))
                .frame(width: ModelColumns.part, alignment: .trailing)
            Text(lang.select("Cache", "缓存"))
                .frame(width: ModelColumns.part, alignment: .trailing)
            Text(lang.select("Requests", "请求数"))
                .frame(width: ModelColumns.requests, alignment: .trailing)
            Text(lang.select("Cost", "费用"))
                .frame(width: ModelColumns.cost, alignment: .trailing)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(ScopePalette.secondaryText)
        .lineLimit(1)
    }
}

private struct ModelDetailRow: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: ModelUsageBreakdown
    let metric: UsageShareMetric
    /// The model's share of the total in the metric; nil when the total is 0.
    let share: Double?
    /// The model's slice color; nil when it has no slice (no value in the metric).
    let swatch: Color?
    let isHighlighted: Bool
    let isExpanded: Bool
    let onToggle: () -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        let shares = ModelShare.toolShares(model.tools, metric: metric)

        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: ModelColumns.spacing) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(ScopePalette.secondaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: ModelColumns.disclosure)
                        .accessibilityHidden(true)

                    swatchView
                        .frame(width: ModelColumns.swatch)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.model)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(model.storedNames.joined(separator: "\n"))
                        HStack(spacing: 8) {
                            ToolSplitBar(shares: shares)
                                .frame(width: 40, height: 5)
                            Text(toolSummary(shares))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(ScopePalette.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .help(toolList(shares))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    figures(model.usage, share: shareText)
                }
                .padding(.horizontal, ScopeMetrics.cardPadding)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(model.model))
            .accessibilityValue(Text([
                isExpanded ? lang.select("Expanded", "已展开") : lang.select("Collapsed", "已收起"),
                figuresDescription(model.usage, share: shareText),
                lang.select("Tools: \(toolList(shares))", "工具：\(toolList(shares))")
            ].joined(separator: lang.select(", ", "，"))))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(lang.select(isExpanded ? "Hides each tool's figures" : "Shows each tool's figures", isExpanded ? "收起各工具明细" : "展开各工具明细"))

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ModelShare.toolShares(model.tools, metric: .tokens).isEmpty ? [] : allToolShares) { toolShare in
                        toolRow(toolShare)
                    }
                }
                .padding(.bottom, 6)
                .transition(.opacity)
            }
        }
        .background(isHighlighted ? ScopePalette.cellHoverFill : Color.clear)
        .onHover(perform: onHover)
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.hover, value: isHighlighted)
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.easeOut(duration: 0.18), value: isExpanded)
    }

    private var shareText: String {
        share.map(ModelStatsFormat.share) ?? "—"
    }

    /// The row's figures with their column names, for VoiceOver.
    private func figuresDescription(_ usage: AggregatedUsage, share: String?) -> String {
        var parts = ["Tokens \(ScopeFormat.tokens(usage.totalTokens))"]
        if let share { parts.append(lang.select("share \(share)", "占比 \(share)")) }
        parts += [
            lang.select("input \(ScopeFormat.tokens(usage.inputTokens))", "输入 \(ScopeFormat.tokens(usage.inputTokens))"),
            lang.select("output \(ScopeFormat.tokens(usage.outputTokens))", "输出 \(ScopeFormat.tokens(usage.outputTokens))"),
            lang.select("cache \(ScopeFormat.tokens(usage.cacheTokens))", "缓存 \(ScopeFormat.tokens(usage.cacheTokens))"),
            ModelStatsFormat.requests(usage.requestCount, lang),
            lang.select("cost \(DecimalFormatting.currency(usage.estimatedCost))", "费用 \(DecimalFormatting.currency(usage.estimatedCost))")
        ]
        return parts.joined(separator: lang.select(", ", "，"))
    }

    /// Every tool that called the model, in the metric's order, including any with no value in it
    /// (e.g. a free model when the metric is cost).
    private var allToolShares: [ToolUsageShare] {
        let measured = ModelShare.toolShares(model.tools, metric: metric)
        let measuredTools = Set(measured.map(\.tool))
        let rest = ToolKind.allCases
            .filter { !measuredTools.contains($0) }
            .compactMap { tool in model.tools[tool].map { ToolUsageShare(tool: tool, usage: $0, fraction: 0) } }
        return measured + rest
    }

    @ViewBuilder
    private var swatchView: some View {
        if let swatch {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(swatch)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(ScopePalette.secondaryText.opacity(0.5), lineWidth: 1)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
        }
    }

    /// The largest tool and its share, and how many others there are: `CodeX 52.4% · +1`, or just
    /// `ClaudeCode` when it is the only one. The full list is the row's tooltip (`toolList`).
    private func toolSummary(_ shares: [ToolUsageShare]) -> String {
        guard let first = shares.first else { return toolList(shares) }
        guard shares.count > 1 else { return first.tool.rawValue }
        return "\(first.tool.rawValue) \(ModelStatsFormat.share(first.fraction)) · +\(shares.count - 1)"
    }

    /// Every tool and its share: `CodeX 52.4% · Hermes 47.6%`. With no value in the metric (a free
    /// model by cost), the tools that called the model.
    private func toolList(_ shares: [ToolUsageShare]) -> String {
        guard !shares.isEmpty else {
            return ToolKind.allCases.filter { model.tools[$0] != nil }.map(\.rawValue).joined(separator: " · ")
        }
        return shares.map { "\($0.tool.rawValue) \(ModelStatsFormat.share($0.fraction))" }.joined(separator: " · ")
    }

    private func figures(_ usage: AggregatedUsage, share: String?) -> some View {
        HStack(spacing: ModelColumns.spacing) {
            Text(ScopeFormat.tokens(usage.totalTokens))
                .foregroundStyle(.primary)
                .frame(width: ModelColumns.tokens, alignment: .trailing)
            Text(share ?? "")
                .fontWeight(.medium)
                .foregroundStyle(.primary)
                .frame(width: ModelColumns.share, alignment: .trailing)
            compact(usage.inputTokens)
            compact(usage.outputTokens)
            compact(usage.cacheTokens)
            Text(ScopeFormat.tokens(usage.requestCount))
                .frame(width: ModelColumns.requests, alignment: .trailing)
            Text(DecimalFormatting.currency(usage.estimatedCost))
                .frame(width: ModelColumns.cost, alignment: .trailing)
        }
        .font(.callout.monospacedDigit())
        .foregroundStyle(ScopePalette.secondaryText)
        .lineLimit(1)
    }

    private func compact(_ tokens: Int) -> some View {
        Text(ScopeFormat.compactTokens(tokens))
            .frame(width: ModelColumns.part, alignment: .trailing)
            .help(ScopeFormat.tokens(tokens))
    }

    private func toolRow(_ toolShare: ToolUsageShare) -> some View {
        HStack(spacing: ModelColumns.spacing) {
            Color.clear.frame(width: ModelColumns.disclosure, height: 1)
            Circle()
                .fill(toolShare.tool.displayColor)
                .frame(width: 7, height: 7)
                .frame(width: ModelColumns.swatch)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                Text(toolShare.tool.rawValue)
                    .font(.callout)
                    .foregroundStyle(.primary)
                Text(lang.select(
                    "\(ModelStatsFormat.share(toolShare.fraction)) of this model",
                    "占该模型 \(ModelStatsFormat.share(toolShare.fraction))"
                ))
                .font(.caption.monospacedDigit())
                .foregroundStyle(ScopePalette.secondaryText)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            figures(toolShare.usage, share: nil)
        }
        .padding(.horizontal, ScopeMetrics.cardPadding)
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(toolShare.tool.rawValue))
        .accessibilityValue(Text([
            lang.select("\(ModelStatsFormat.share(toolShare.fraction)) of this model", "占该模型 \(ModelStatsFormat.share(toolShare.fraction))"),
            figuresDescription(toolShare.usage, share: nil)
        ].joined(separator: lang.select(", ", "，"))))
    }
}

/// A thin bar split by tool, each tool's part in its color with a hairline gap between parts.
private struct ToolSplitBar: View {
    let shares: [ToolUsageShare]

    var body: some View {
        GeometryReader { proxy in
            let gap: CGFloat = shares.count > 1 ? 1.5 : 0
            let available = max(0, proxy.size.width - gap * CGFloat(max(0, shares.count - 1)))
            HStack(spacing: gap) {
                ForEach(shares) { share in
                    Rectangle()
                        .fill(share.tool.displayColor)
                        .frame(width: max(1.5, available * share.fraction))
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
            .background(shares.isEmpty ? ScopePalette.insetFill : Color.clear)
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}
