import Charts
import SwiftUI
import TokenScopeCore

struct TrendChartView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let buckets: [TrendBucket]

    /// Grow-in progress per bar, keyed by `ChartBar.key`.
    @State private var barScales: [String: Double] = [:]
    @State private var hoveredKey: String?

    private enum TokenSeries: String, CaseIterable {
        case cache
        case input
        case output
    }

    /// One bar. Its key is the bucket's position, never its label: buckets exist only for periods
    /// with usage and are labelled just "HH:00" / "MM-dd" / "yyyy-MM", so an hourly custom range
    /// over two days, or a DST fall-back day, has two buckets with the same label. Keyed by label,
    /// those would be stacked into one bar (and a dictionary built from the labels would trap).
    private struct ChartBar: Identifiable {
        let key: String
        let bucket: TrendBucket
        var id: String { key }
    }

    private struct ChartSegment: Identifiable {
        let id: String
        let key: String
        let label: String
        let series: TokenSeries
        let tokens: Double
    }

    private var visibleBuckets: [TrendBucket] {
        Array(buckets.suffix(18))
    }

    private var bars: [ChartBar] {
        visibleBuckets.enumerated().map { ChartBar(key: String($0.offset), bucket: $0.element) }
    }

    /// Restarts the grow-in when the set of periods changes (another range), not on every refresh.
    private var growKey: [String] {
        visibleBuckets.map(\.label)
    }

    private func bucket(forKey key: String) -> TrendBucket? {
        guard let index = Int(key), visibleBuckets.indices.contains(index) else { return nil }
        return visibleBuckets[index]
    }

    private var yDomainMax: Double {
        let rawMax = visibleBuckets
            .map { max($0.totalTokens, $0.inputTokens + $0.outputTokens + $0.cacheTokens) }
            .max() ?? 0
        return max(Double(rawMax) * 1.06, 1)
    }

    private var hoveredBar: ChartBar? {
        guard let hoveredKey, let bucket = bucket(forKey: hoveredKey) else { return nil }
        return ChartBar(key: hoveredKey, bucket: bucket)
    }

    private var segments: [ChartSegment] {
        // Stack order bottom → top: Cache, Input, Output (at most 18 * 3 = 54 segments).
        let bars = self.bars
        var result: [ChartSegment] = []
        result.reserveCapacity(bars.count * 3)
        for bar in bars {
            let bucket = bar.bucket
            let scale = reduceMotion ? 1.0 : (barScales[bar.key] ?? 0.0)
            result.append(ChartSegment(id: "\(bar.key)-cache", key: bar.key, label: bucket.label, series: .cache, tokens: Double(bucket.cacheTokens) * scale))
            result.append(ChartSegment(id: "\(bar.key)-input", key: bar.key, label: bucket.label, series: .input, tokens: Double(bucket.inputTokens) * scale))
            result.append(ChartSegment(id: "\(bar.key)-output", key: bar.key, label: bucket.label, series: .output, tokens: Double(bucket.outputTokens) * scale))
        }
        return result
    }

    /// Keys of the bars whose labels the X axis shows, so labels never crowd on narrower widths.
    private var axisKeys: [String] {
        let keys = bars.map(\.key)
        guard keys.count > 10 else { return keys }
        let step = keys.count > 14 ? 3 : 2
        var result: [String] = []
        for (index, key) in keys.enumerated() {
            let isLast = index == keys.count - 1
            if isLast {
                result.append(key)
            } else if index % step == 0, (keys.count - 1 - index) >= step {
                result.append(key)
            }
        }
        return result
    }

    private func seriesName(_ series: TokenSeries) -> String {
        switch series {
        case .cache: return lang.select("Cache", "缓存")
        case .input: return lang.select("Input", "输入")
        case .output: return lang.select("Output", "输出")
        }
    }

    var body: some View {
        ScopeCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(lang.select("Tokens Trend", "Tokens 趋势"))
                        .font(.headline)
                    Spacer(minLength: 8)
                    HStack(spacing: 12) {
                        legendItem(lang.select("Input", "输入"), color: ScopePalette.chartInput)
                        legendItem(lang.select("Output", "输出"), color: ScopePalette.chartOutput)
                        legendItem(lang.select("Cache", "缓存"), color: ScopePalette.chartCache)
                    }
                }

                if visibleBuckets.isEmpty {
                    ContentUnavailableView(
                        lang.select("No trend data", "暂无趋势数据"),
                        systemImage: "chart.bar.xaxis",
                        description: Text(lang.select(
                            "Hourly / daily / monthly trend appears after refresh or import",
                            "刷新或导入数据后显示逐小时/每日/每月趋势"
                        ))
                    )
                    .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    Chart {
                        if let hoveredBar {
                            RuleMark(x: .value(lang.select("Period", "时间"), hoveredBar.key))
                                .foregroundStyle(ScopePalette.accent.opacity(0.35))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .zIndex(-1)
                        }

                        ForEach(segments) { segment in
                            BarMark(
                                x: .value(lang.select("Period", "时间"), segment.key),
                                y: .value("Tokens", segment.tokens)
                            )
                            .foregroundStyle(by: .value("Series", segment.series.rawValue))
                            .cornerRadius(3)
                            .opacity(hoveredKey == nil || hoveredKey == segment.key ? 1.0 : 0.42)
                            .accessibilityLabel(Text(segment.label))
                            .accessibilityValue(Text("\(seriesName(segment.series)) \(ScopeFormat.tokens(Int(segment.tokens.rounded())))"))
                        }
                    }
                    .chartForegroundStyleScale([
                        TokenSeries.cache.rawValue: barGradient(for: ScopePalette.chartCache),
                        TokenSeries.input.rawValue: barGradient(for: ScopePalette.chartInput),
                        TokenSeries.output.rawValue: barGradient(for: ScopePalette.chartOutput)
                    ])
                    .chartYScale(domain: 0...yDomainMax)
                    // Fixed bar order. A categorical axis otherwise orders values by first appearance,
                    // and the hover rule is declared before the bars: hovering moved that bar to the
                    // left edge, under the pointer came another bar, and the chart reshuffled endlessly.
                    .chartXScale(domain: bars.map(\.key))
                    .chartLegend(.hidden)
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(ScopePalette.separator.opacity(0.48))
                            AxisValueLabel {
                                if let doubleVal = value.as(Double.self) {
                                    Text(ScopeFormat.compactTokens(Int(doubleVal.rounded())))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(ScopePalette.secondaryText)
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: axisKeys) { value in
                            AxisValueLabel {
                                if let key = value.as(String.self), let bucket = bucket(forKey: key) {
                                    // Wider than a narrow bar's band; neighbours are skipped (axisKeys), so it can overflow.
                                    Text(bucket.label)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(ScopePalette.secondaryText)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            }
                        }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geometry in
                            ZStack(alignment: .topLeading) {
                                Rectangle()
                                    .fill(.clear)
                                    .contentShape(Rectangle())
                                    .onContinuousHover { phase in
                                        switch phase {
                                        case .active(let location):
                                            guard let plotFrame = proxy.plotFrame else {
                                                hoveredKey = nil
                                                return
                                            }
                                            let frame = geometry[plotFrame]
                                            let xInPlot = location.x - frame.origin.x
                                            guard xInPlot >= 0, xInPlot <= frame.width,
                                                  location.y >= frame.origin.y, location.y <= frame.maxY else {
                                                hoveredKey = nil
                                                return
                                            }
                                            if let key: String = proxy.value(atX: xInPlot), bucket(forKey: key) != nil {
                                                if hoveredKey != key {
                                                    hoveredKey = key
                                                }
                                            } else {
                                                hoveredKey = nil
                                            }
                                        case .ended:
                                            hoveredKey = nil
                                        }
                                    }

                                if let hoveredBar,
                                   let plotFrame = proxy.plotFrame,
                                   let xPos = proxy.position(forX: hoveredBar.key) {
                                    let frame = geometry[plotFrame]
                                    let cardWidth: CGFloat = 204
                                    let gap: CGFloat = 14
                                    let anchorX = frame.origin.x + xPos
                                    let placeOnRight = anchorX + gap + cardWidth <= frame.maxX
                                    let rawX = placeOnRight ? (anchorX + gap) : (anchorX - gap - cardWidth)
                                    let clampedX = min(max(rawX, frame.origin.x + 4), max(frame.origin.x + 4, frame.maxX - cardWidth - 4))

                                    TrendHoverReadout(bucket: hoveredBar.bucket)
                                        .frame(width: cardWidth)
                                        .offset(x: clampedX, y: frame.origin.y + 6)
                                        .allowsHitTesting(false)
                                        .transition(
                                            reduceMotion
                                                ? .opacity
                                                : .opacity.combined(with: .scale(scale: 0.96, anchor: placeOnRight ? .leading : .trailing))
                                        )
                                }
                            }
                            .animation(
                                reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.chartHover,
                                value: hoveredKey
                            )
                        }
                    }
                    .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.chartHover, value: hoveredKey)
                    .animation(reduceMotion ? nil : ScopeMotion.chartValueUpdate, value: visibleBuckets)
                    .frame(minHeight: 204)
                    .accessibilityLabel(lang.select("Tokens trend chart", "Tokens 趋势图"))
                    .task(id: growKey) {
                        hoveredKey = nil
                        let keys = bars.map(\.key)
                        guard !keys.isEmpty else {
                            barScales = [:]
                            return
                        }
                        if reduceMotion {
                            barScales = Self.scales(for: keys, value: 1.0)
                            return
                        }
                        var reset = Transaction()
                        reset.disablesAnimations = true
                        withTransaction(reset) {
                            barScales = Self.scales(for: keys, value: 0.0)
                        }
                        await Task.yield()
                        guard !Task.isCancelled else { return }

                        let count = keys.count
                        let maxStaggerSpan = 0.16
                        let step = count > 1 ? min(0.014, maxStaggerSpan / Double(count - 1)) : 0
                        for (index, key) in keys.enumerated() {
                            withAnimation(ScopeMotion.chartBarGrow.delay(Double(index) * step)) {
                                barScales[key] = 1.0
                            }
                        }
                    }
                    .onChange(of: reduceMotion) { _, reduced in
                        if reduced {
                            barScales = Self.scales(for: bars.map(\.key), value: 1.0)
                        }
                    }
                }
            }
        }
    }

    private static func scales(for keys: [String], value: Double) -> [String: Double] {
        Dictionary(keys.map { ($0, value) }, uniquingKeysWith: { first, _ in first })
    }

    private func barGradient(for color: Color) -> LinearGradient {
        LinearGradient(
            colors: [
                color,
                color.opacity(theme.scheme == .dark ? 0.72 : 0.78)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func legendItem(_ text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(ScopePalette.secondaryText)
        }
    }
}

private struct TrendHoverReadout: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let bucket: TrendBucket

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ScopeMetrics.popoverCornerRadius, style: .continuous)
        let content = VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(bucket.label)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text(ScopeFormat.tokens(bucket.totalTokens))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                readoutRow(
                    label: lang.select("Input", "输入"),
                    value: bucket.inputTokens,
                    color: ScopePalette.chartInput
                )
                readoutRow(
                    label: lang.select("Output", "输出"),
                    value: bucket.outputTokens,
                    color: ScopePalette.chartOutput
                )
                readoutRow(
                    label: lang.select("Cache", "缓存"),
                    value: bucket.cacheTokens,
                    color: ScopePalette.chartCache
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)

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

    private func readoutRow(label: String, value: Int, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(label)
                .font(.caption2)
                .foregroundStyle(ScopePalette.secondaryText)
            Spacer(minLength: 6)
            Text(ScopeFormat.tokens(value))
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }
}

struct BudgetOverviewView: View {
    @Environment(\.appLanguage) private var lang
    let rows: [BudgetProgressSnapshot]
    @Binding var budgetProgressMode: BudgetProgressMode
    var showsCardChrome: Bool = true

    var body: some View {
        if showsCardChrome {
            ScopeCard {
                content
            }
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                Text(lang.select("Budgets", "预算概览"))
                    .font(.headline)
                Spacer(minLength: 4)
                Picker(lang.select("Budget Progress", "预算进度"), selection: $budgetProgressMode) {
                    ForEach(BudgetProgressMode.allCases) { mode in
                        Text(mode.displayName(lang)).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 132)
                .accessibilityLabel(lang.select("Budget Progress", "预算进度"))
            }

            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    BudgetRowView(row: row, appearDelay: Double(index) * 0.04)
                }
            }
        }
    }
}

private struct BudgetRowView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let row: BudgetProgressSnapshot
    let appearDelay: Double

    @State private var exceededBounceCount = 0
    @State private var wasExceeded = false

    private var isExceeded: Bool { row.activeProgress >= 1 }

    private var tint: Color {
        if row.activeProgress >= 1 { return ScopePalette.statusDanger }
        if row.activeProgress >= 0.8 { return ScopePalette.statusWarning }
        return ScopePalette.statusSuccess
    }

    private var textTint: Color {
        if row.activeProgress >= 1 { return ScopePalette.statusDangerText }
        if row.activeProgress >= 0.8 { return ScopePalette.statusWarningText }
        return .primary
    }

    var body: some View {
        let rule = row.rule
        let usage = row.usage
        let progress = row.activeProgress

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(rule.period.displayName(lang))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                if isExceeded {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(tint)
                        .symbolEffect(.bounce, value: exceededBounceCount)
                        .accessibilityLabel(lang.select("Budget exceeded", "超出预算"))
                } else if progress >= 0.8 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(tint)
                        .accessibilityLabel(lang.select("Approaching budget limit", "接近预算上限"))
                }
                Text("\(Int(progress * 100))%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(textTint)
                    .numericRoll(value: progress * 100, reduceMotion: reduceMotion)
            }

            ThinMeterBar(fraction: progress, tint: tint, appearDelay: appearDelay)

            VStack(alignment: .leading, spacing: 2) {
                Text(lang.select(
                    "Tokens \(Int(row.tokenProgress * 100))% · Cost \(Int(row.costProgress * 100))%",
                    "Tokens \(Int(row.tokenProgress * 100))% · 费用 \(Int(row.costProgress * 100))%"
                ))
                Text("\(ScopeFormat.tokens(usage.totalTokens)) / \(ScopeFormat.tokens(rule.tokenLimit)) · \(DecimalFormatting.currency(usage.estimatedCost)) / \(DecimalFormatting.currency(rule.costLimit))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(ScopePalette.secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .task(id: isExceeded) {
            if isExceeded {
                guard !wasExceeded else { return }
                wasExceeded = true
                guard !reduceMotion else { return }
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                exceededBounceCount += 1
            } else {
                wasExceeded = false
            }
        }
    }
}
