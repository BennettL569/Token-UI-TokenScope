import SwiftUI
import TokenScopeCore

struct DashboardView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ScopeMetrics.sectionSpacing) {
                PageHeader(
                    title: lang.select("Dashboard", "仪表盘"),
                    subtitle: lang.select("Local AI token usage and cost overview", "本地 AI Token 用量与费用概览")
                )

                RangeFilterBar()

                AnimatedBannerSlot(value: store.errorMessage) {
                    if let error = store.errorMessage, !error.isEmpty {
                        InlineNoticeBanner(
                            tone: .warning,
                            title: lang.select(
                                "Some sources failed to sync — totals may be incomplete.",
                                "部分数据源同步失败，统计可能不完整。"
                            ),
                            message: error
                        )
                    }
                }

                metricsSection

                ScopeGlassContainer(spacing: 12) {
                    HStack(alignment: .top, spacing: ScopeMetrics.sectionSpacing) {
                        TrendChartView(buckets: store.dashboardSnapshot.trend)
                            .frame(maxWidth: .infinity)
                        BudgetOverviewView(
                            rows: store.dashboardSnapshot.budgetRows,
                            budgetProgressMode: $store.budgetProgressMode
                        )
                        .frame(width: 324)
                    }
                }

                ScopeGlassContainer(spacing: 12) {
                    HStack(alignment: .top, spacing: ScopeMetrics.sectionSpacing) {
                        ToolDistributionView(
                            groups: store.dashboardSnapshot.toolGroups,
                            activeFilterSummary: activeFilterSummary,
                            onClearFilter: activeFilterSummary == nil ? nil : { store.clearSearchAndToolFilter() }
                        )
                        .frame(minWidth: 340, idealWidth: 384, maxWidth: 424)

                        RecentUsageView(records: store.dashboardSnapshot.recentRecords)
                            .frame(maxWidth: .infinity)
                    }
                    // Both cards take the taller one's height.
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, ScopeMetrics.pageHorizontalPadding)
            .padding(.vertical, ScopeMetrics.pageVerticalPadding)
        }
        .scrollIndicators(.automatic)
    }

    private var activeFilterSummary: String? {
        store.activeFilterSummary(lang)
    }

    private var metricsSection: some View {
        let snapshot = store.dashboardSnapshot
        // Cache creation is only meaningful for Claude Code (Anthropic bills cache writes as a
        // distinct category). When filtered to any other single tool with no cache creation, show
        // "N/A" instead of a misleading 0 — matching the Usage table — and explain why.
        let cacheCreationUnavailable = (store.selectedTool.map { !$0.reportsCacheCreation } ?? false)
            && snapshot.selected.cacheCreationTokens == 0
        let cacheCreationHint: String? = {
            guard cacheCreationUnavailable, let tool = store.selectedTool else { return nil }
            return lang.select(
                "Only Claude Code reports cache-creation (write) tokens separately; \(tool.rawValue) doesn't, so this shows N/A.",
                "仅 Claude Code 会单独上报缓存创建（写入）token，\(tool.rawValue) 不区分，因此显示 N/A。"
            )
        }()

        return ScopeGlassContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 12) {
                // Tier 1: Primary time-horizon headlines (Today, This Week, This Month).
                HStack(spacing: ScopeMetrics.sectionSpacing) {
                    HeadlineMetricCard(
                        title: lang.select("Today Tokens", "今日 Tokens"),
                        value: ScopeFormat.tokens(snapshot.today.totalTokens),
                        numericValue: Double(snapshot.today.totalTokens),
                        subtitle: DecimalFormatting.currency(snapshot.today.estimatedCost),
                        subtitleNumericValue: NSDecimalNumber(decimal: snapshot.today.estimatedCost).doubleValue,
                        emphasizeSubtitle: true,
                        glassTint: ScopePalette.heroGlassTint
                    )
                    HeadlineMetricCard(
                        title: lang.select("This Week Tokens", "本周 Tokens"),
                        value: ScopeFormat.tokens(snapshot.week.totalTokens),
                        numericValue: Double(snapshot.week.totalTokens),
                        subtitle: lang.select(
                            "Cache hit \(ScopeFormat.percent(snapshot.week.cacheHitRate))",
                            "缓存命中 \(ScopeFormat.percent(snapshot.week.cacheHitRate))"
                        ),
                        subtitleNumericValue: snapshot.week.cacheHitRate
                    )
                    HeadlineMetricCard(
                        title: lang.select("This Month Tokens", "本月 Tokens"),
                        value: ScopeFormat.tokens(snapshot.month.totalTokens),
                        numericValue: Double(snapshot.month.totalTokens),
                        subtitle: lang.select(
                            "Cache hit \(ScopeFormat.percent(snapshot.month.cacheHitRate))",
                            "缓存命中 \(ScopeFormat.percent(snapshot.month.cacheHitRate))"
                        ),
                        subtitleNumericValue: snapshot.month.cacheHitRate
                    )
                }

                // Tier 2: Filtered range & breakdown ledger strip (5 compact metrics divided by hairlines).
                ScopeCard(padding: 0) {
                    HStack(spacing: 0) {
                        SecondaryMetricCell(
                            title: lang.select("Selected Range Tokens", "所选范围 Tokens"),
                            value: ScopeFormat.tokens(snapshot.selected.totalTokens),
                            numericValue: Double(snapshot.selected.totalTokens),
                            subtitle: selectedRangeSubtitle(usage: snapshot.selected)
                        )
                        Divider()
                        SecondaryMetricCell(
                            title: lang.select("Requests", "请求数"),
                            value: ScopeFormat.tokens(snapshot.selected.requestCount),
                            numericValue: Double(snapshot.selected.requestCount),
                            subtitle: lang.select(
                                "All \(ScopeFormat.tokens(snapshot.all.requestCount)) requests",
                                "全部 \(ScopeFormat.tokens(snapshot.all.requestCount)) 次"
                            )
                        )
                        Divider()
                        SecondaryMetricCell(
                            title: lang.select("Cache Creation", "缓存创建"),
                            value: cacheCreationUnavailable ? "N/A" : ScopeFormat.tokens(snapshot.selected.cacheCreationTokens),
                            numericValue: cacheCreationUnavailable ? nil : Double(snapshot.selected.cacheCreationTokens),
                            subtitle: lang.select(
                                "Cache read \(ScopeFormat.tokens(snapshot.selected.cacheReadTokens))",
                                "缓存读取 \(ScopeFormat.tokens(snapshot.selected.cacheReadTokens))"
                            ),
                            isMutedValue: cacheCreationUnavailable,
                            hint: cacheCreationHint
                        )
                        Divider()
                        SecondaryMetricCell(
                            title: lang.select("Cache Hit", "缓存命中"),
                            value: ScopeFormat.percent(snapshot.selected.cacheHitRate),
                            numericValue: snapshot.selected.cacheHitRate,
                            subtitle: lang.select(
                                "Selected-range cache \(ScopeFormat.tokens(snapshot.selected.cacheTokens)) tokens",
                                "所选范围缓存 \(ScopeFormat.tokens(snapshot.selected.cacheTokens)) tokens"
                            )
                        )
                        Divider()
                        SecondaryMetricCell(
                            title: lang.select("All Tokens", "全部 Tokens"),
                            value: ScopeFormat.tokens(snapshot.all.totalTokens),
                            numericValue: Double(snapshot.all.totalTokens),
                            subtitle: lang.select(
                                "Cache \(ScopeFormat.tokens(snapshot.all.cacheTokens)) · hit \(ScopeFormat.percent(snapshot.all.cacheHitRate))",
                                "缓存 \(ScopeFormat.tokens(snapshot.all.cacheTokens)) · 命中 \(ScopeFormat.percent(snapshot.all.cacheHitRate))"
                            )
                        )
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func selectedRangeSubtitle(usage: AggregatedUsage) -> String {
        if store.usesCustomDateRange {
            let separator = lang.select(" to ", " 至 ")
            return "\(ScopeFormat.date(store.customDateRange.start))\(separator)\(ScopeFormat.date(store.customDateRange.end)) · \(DecimalFormatting.currency(usage.estimatedCost))"
        }
        return "\(store.selectedRange.displayName(lang)) · \(DecimalFormatting.currency(usage.estimatedCost))"
    }
}

private struct HeadlineMetricCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let value: String
    let numericValue: Double
    let subtitle: String
    var subtitleNumericValue: Double? = nil
    var emphasizeSubtitle: Bool = false
    var glassTint: Color? = nil

    var body: some View {
        ScopeCard(interactive: true, glassTint: glassTint) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ScopePalette.secondaryText)
                    .lineLimit(1)

                Text(value)
                    .font(.system(size: 26, weight: .semibold, design: .default))
                    .tracking(-0.4)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .numericRoll(value: numericValue, reduceMotion: reduceMotion)

                Group {
                    if let subtitleNumericValue {
                        Text(subtitle)
                            .numericRoll(value: subtitleNumericValue, reduceMotion: reduceMotion)
                    } else {
                        Text(subtitle)
                    }
                }
                .font(.callout.monospacedDigit().weight(emphasizeSubtitle ? .semibold : .regular))
                .foregroundStyle(emphasizeSubtitle ? ScopePalette.accentText : ScopePalette.secondaryText)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SecondaryMetricCell: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    let title: String
    let value: String
    var numericValue: Double? = nil
    let subtitle: String
    var isMutedValue: Bool = false
    var hint: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ScopePalette.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if let hint {
                    Image(systemName: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(ScopePalette.secondaryText)
                        .accessibilityLabel(hint)
                }
            }
            .help(hint ?? "")

            Group {
                if let numericValue {
                    Text(value)
                        .numericRoll(value: numericValue, reduceMotion: reduceMotion)
                } else {
                    Text(value)
                }
            }
            .font(.system(size: 17, weight: .semibold, design: .default))
            .monospacedDigit()
            .foregroundStyle(isMutedValue ? ScopePalette.secondaryText : .primary)
            .minimumScaleFactor(0.75)
            .lineLimit(1)

            Text(subtitle)
                .font(.caption.monospacedDigit())
                .foregroundStyle(ScopePalette.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(isHovered ? ScopePalette.cellHoverFill : Color.clear)
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.hover, value: isHovered)
        .onHover { hovering in
            if isHovered != hovering { isHovered = hovering }
        }
    }
}

struct RangeFilterBar: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @FocusState private var searchFocused: Bool

    /// Local mirror of the search field. Keystrokes update this immediately, but the store's
    /// `searchText` (which drives the full-record-set dashboard rebuild) is only updated after
    /// a short pause, so fast typing no longer triggers an O(records) rebuild per keystroke.
    @State private var searchDraft = ""
    /// Local mirror of the custom date pickers. Picking/scrubbing a date updates these instantly
    /// (the pickers stay responsive), but the store's `customDateRange` — which invalidates the
    /// trend cache and rebuilds the dashboard over the whole record set — is only updated after a
    /// short pause, so adjusting the range no longer rebuilds on every intermediate value.
    @State private var customStartDraft = Date()
    @State private var customEndDraft = Date()

    var body: some View {
        FilterBarSurface(padding: ScopeMetrics.filterBarPadding) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    Picker(lang.select("Time Range", "时间范围"), selection: $store.selectedRange) {
                        ForEach(TimeRange.allCases) { range in
                            Text(range.displayName(lang)).tag(range)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityLabel(lang.select("Time Range", "时间范围"))

                    Picker(
                        lang.select("Tool", "工具"),
                        selection: Binding(
                            get: { store.selectedTool ?? ToolKind?.none },
                            set: { store.selectedTool = $0 }
                        )
                    ) {
                        Text(lang.select("All Tools", "全部工具")).tag(ToolKind?.none)
                        ForEach(ToolKind.allCases) { tool in
                            Text(tool.rawValue).tag(Optional(tool))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 164)
                    .accessibilityLabel(lang.select("Tool", "工具"))

                    Spacer(minLength: 8)

                    Toggle(lang.select("Custom", "自定义"), isOn: $store.usesCustomDateRange)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .fixedSize()
                }

                if store.usesCustomDateRange {
                    Divider()
                    HStack(alignment: .center, spacing: 8) {
                        Text(lang.select("Custom Range", "自定义范围"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        DatePicker(lang.select("Start", "开始"), selection: $customStartDraft, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .frame(width: 118)
                            .accessibilityLabel(lang.select("Start", "开始"))
                        Text(lang.select("to", "至"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        DatePicker(lang.select("End", "结束"), selection: $customEndDraft, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .frame(width: 118)
                            .accessibilityLabel(lang.select("End", "结束"))
                        Spacer(minLength: 0)
                    }
                    .onAppear {
                        customStartDraft = store.customDateRange.start
                        customEndDraft = store.customDateRange.end
                    }
                    .task(id: "\(customStartDraft.timeIntervalSince1970)|\(customEndDraft.timeIntervalSince1970)") {
                        // Debounce: a new date value cancels this task before the sleep elapses,
                        // so only the value the user settles on triggers a dashboard rebuild.
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled else { return }
                        let next = CustomDateRange(start: customStartDraft, end: customEndDraft)
                        if store.customDateRange != next { store.customDateRange = next }
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }

                searchField
            }
            .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.easeOut(duration: 0.18), value: store.usesCustomDateRange)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var searchField: some View {
        let shape = RoundedRectangle(cornerRadius: ScopeMetrics.innerCornerRadius, style: .continuous)
        let useOpaque = reduceTransparency || theme.isHighContrast
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.callout)
                .foregroundStyle(searchFocused ? ScopePalette.accent : .secondary)
                .accessibilityHidden(true)

            TextField(
                lang.select("Search account / model / API Key identity", "搜索账号 / 模型 / API Key 标识"),
                text: $searchDraft
            )
            .textFieldStyle(.plain)
            .font(.callout)
            .focused($searchFocused)
            .onAppear { if searchDraft != store.searchText { searchDraft = store.searchText } }
            .task(id: searchDraft) {
                // Debounce: a new keystroke cancels this task before the sleep elapses.
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, store.searchText != searchDraft else { return }
                store.searchText = searchDraft
            }
            // Reflect external clears (e.g. the tool-distribution "Clear filter" button) back
            // into the field; otherwise the draft would re-push the stale term after debounce.
            .onChange(of: store.searchText) { _, newValue in
                if newValue != searchDraft { searchDraft = newValue }
            }

            if !searchDraft.isEmpty {
                Button {
                    searchDraft = ""
                    if !store.searchText.isEmpty { store.searchText = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(lang.select("Clear search", "清除搜索"))
                .accessibilityLabel(lang.select("Clear search", "清除搜索"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(useOpaque ? Color(nsColor: .textBackgroundColor) : ScopePalette.searchFieldFill, in: shape)
        .overlay(
            shape.strokeBorder(
                searchFocused ? ScopePalette.accent.opacity(0.75) : theme.cardBorder,
                lineWidth: searchFocused ? 1.5 : (theme.isHighContrast ? 1.5 : 1)
            )
        )
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.easeOut(duration: 0.15), value: searchFocused)
    }
}

extension UsageStore {
    /// Describes the active search / tool filter (the dimensions that filter the tool distribution,
    /// the model statistics, the `selected`-range and request cards), or `nil` when neither is set.
    /// Used to explain an empty view as "filtered out" rather than "no data", and to offer a
    /// one-click clear.
    func activeFilterSummary(_ lang: AppLanguage) -> String? {
        var parts: [String] = []
        if !searchText.isEmpty {
            parts.append(lang.select("search “\(searchText)”", "搜索 “\(searchText)”"))
        }
        if let tool = selectedTool {
            parts.append(lang.select("tool \(tool.rawValue)", "工具 \(tool.rawValue)"))
        }
        guard !parts.isEmpty else { return nil }
        let joined = parts.joined(separator: lang.select(", ", "，"))
        return lang.select("Current filter: \(joined)", "当前筛选：\(joined)")
    }

    /// Clears the search and tool filter.
    func clearSearchAndToolFilter() {
        searchText = ""
        selectedTool = nil
    }
}
