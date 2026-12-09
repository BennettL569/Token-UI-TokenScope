import SwiftUI
import TokenScopeCore

struct ToolDistributionView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let groups: [ToolKind: AggregatedUsage]
    /// When a search / tool filter is hiding all rows, this describes it (e.g. `搜索 “zhang”`) so the
    /// empty state can say "nothing matches the filter" instead of the misleading "no data" message.
    /// `nil` means no filter is active, so an empty `groups` really is "no data in this range".
    var activeFilterSummary: String? = nil
    /// Clears the active search / tool filter; shown as a one-click button in the filtered empty state.
    var onClearFilter: (() -> Void)? = nil

    var body: some View {
        ScopeCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(lang.select("Tool Distribution", "工具分布"))
                    .font(.headline)

                if groups.isEmpty {
                    if let activeFilterSummary {
                        ContentUnavailableView {
                            Label(
                                lang.select("No tools match the current filter", "没有符合当前筛选的工具用量"),
                                systemImage: "line.3.horizontal.decrease.circle"
                            )
                        } description: {
                            Text(activeFilterSummary)
                        } actions: {
                            if let onClearFilter {
                                Button(lang.select("Clear filter", "清除筛选")) { onClearFilter() }
                                    .buttonStyle(.borderedProminent)
                                    .tint(ScopePalette.accent)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 220)
                    } else {
                        ContentUnavailableView(
                            lang.select("No tool stats yet", "暂无工具统计"),
                            systemImage: "square.stack.3d.up.slash"
                        )
                        .frame(maxWidth: .infinity, minHeight: 220)
                    }
                } else {
                    let maxTokens = max(groups.values.map(\.totalTokens).max() ?? 1, 1)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(ToolKind.allCases.enumerated()), id: \.element.id) { index, tool in
                            toolRow(
                                tool: tool,
                                usage: groups[tool],
                                maxTokens: maxTokens,
                                appearDelay: Double(index) * 0.018
                            )
                        }
                    }
                }
            }
        }
    }

    private func toolRow(tool: ToolKind, usage: AggregatedUsage?, maxTokens: Int, appearDelay: Double) -> some View {
        let value = usage?.totalTokens ?? 0
        let cacheHitRate = usage?.cacheHitRate ?? 0
        let requests = usage?.requestCount ?? 0
        let cachePercent = ScopeFormat.percent(cacheHitRate)
        let isActive = value > 0

        return HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(tool.displayColor.opacity(isActive ? 1.0 : 0.45))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(tool.rawValue)
                    .font(.callout)
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 122, alignment: .leading)

            ThinMeterBar(
                fraction: Double(value) / Double(maxTokens),
                tint: tool.displayColor,
                appearDelay: appearDelay
            )

            VStack(alignment: .trailing, spacing: 1) {
                Text(ScopeFormat.tokens(value))
                    .font(.callout.weight(isActive ? .medium : .regular).monospacedDigit())
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .numericRoll(value: Double(value), reduceMotion: reduceMotion)
                Text(lang.select(
                    "Cache \(cachePercent) · \(ScopeFormat.tokens(requests)) req",
                    "缓存 \(cachePercent) · \(ScopeFormat.tokens(requests)) 次"
                ))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .frame(width: 118, alignment: .trailing)
        }
    }
}

struct RecentUsageView: View {
    @Environment(\.appLanguage) private var lang
    let records: [UsageRecord]

    var body: some View {
        ScopeCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(lang.select("Recent Detail", "最近明细"))
                    .font(.headline)
                    .padding(.horizontal, ScopeMetrics.cardPadding)
                    .padding(.vertical, 12)

                Divider()

                if records.isEmpty {
                    ContentUnavailableView(
                        lang.select("No recent activity", "暂无最近记录"),
                        systemImage: "clock"
                    )
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    Table(records) {
                        TableColumn(lang.select("Time", "时间")) { record in
                            Text(TimeFormatting.short(record.timestamp))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .width(min: 78, ideal: 86)

                        TableColumn(lang.select("Tool", "工具")) { record in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(record.source.displayColor)
                                    .frame(width: 7, height: 7)
                                    .accessibilityHidden(true)
                                Text(record.source.rawValue)
                                    .lineLimit(1)
                            }
                        }
                        .width(min: 84, ideal: 100)

                        TableColumn(lang.select("Model", "模型")) { record in
                            Text(ModelName.display(record.model))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(record.model)
                        }
                        .width(min: 92, ideal: 128)

                        TableColumn("Tokens") { record in
                            Text(ScopeFormat.tokens(record.totalTokens))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 62, ideal: 76)
                        .alignment(.trailing)

                        TableColumn(lang.select("Cost", "费用")) { record in
                            Text(DecimalFormatting.currency(record.estimatedCost))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 62, ideal: 74)
                        .alignment(.trailing)
                    }
                    .tableStyle(.inset(alternatesRowBackgrounds: true))
                    .frame(minHeight: 330)
                }
            }
        }
    }
}

struct UsageDetailView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: UsageRecord.ID?

    private static let maxDisplayedRows = 2_000

    var body: some View {
        let matchingRecords = store.filteredRecords()
        let totalCount = matchingRecords.count
        let isCapped = totalCount > Self.maxDisplayedRows
        let displayedRecords = isCapped
            ? Array(matchingRecords.prefix(Self.maxDisplayedRows))
            : matchingRecords

        VStack(alignment: .leading, spacing: ScopeMetrics.sectionSpacing) {
            PageHeader(
                title: lang.select("Usage Detail", "用量明细"),
                subtitle: lang.select(
                    "Filter and search by tool, account, API Key identity, model",
                    "按工具、账号、API Key 标识、模型筛选和搜索"
                )
            ) {
                Text(rowCountSummary(total: totalCount, shown: displayedRecords.count, isCapped: isCapped))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .numericRoll(value: Double(totalCount), reduceMotion: reduceMotion)
            }

            RangeFilterBar()

            ScopeCard(padding: 0) {
                Table(displayedRecords, selection: $selected) {
                    // A table takes at most ten columns at one level, hence the groups.
                    Group {
                        TableColumn(lang.select("Time", "时间")) { (record: UsageRecord) in
                            Text(TimeFormatting.full(record.timestamp))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .width(min: 136, ideal: 146)

                        TableColumn(lang.select("Tool", "工具")) { (record: UsageRecord) in
                            Text(record.source.rawValue)
                                .lineLimit(1)
                        }
                        .width(min: 88, ideal: 104)

                        TableColumn(lang.select("Account", "账号")) { (record: UsageRecord) in
                            Text(record.accountId)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .width(min: 80, ideal: 112)

                        TableColumn("API Key") { (record: UsageRecord) in
                            Text(record.apiKeyHash)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .width(min: 76, ideal: 100)

                        TableColumn(lang.select("Model", "模型")) { (record: UsageRecord) in
                            Text(ModelName.display(record.model))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(record.model)
                        }
                        .width(min: 112, ideal: 148)
                    }
                    Group {
                        TableColumn(lang.select("Input", "输入")) { (record: UsageRecord) in
                            Text(ScopeFormat.tokens(record.inputTokens))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 64, ideal: 76)
                        .alignment(.trailing)

                        TableColumn(lang.select("Output", "输出")) { (record: UsageRecord) in
                            Text(ScopeFormat.tokens(record.outputTokens))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 64, ideal: 76)
                        .alignment(.trailing)

                        TableColumn(lang.select("Cache Read", "缓存读取")) { (record: UsageRecord) in
                            Text(ScopeFormat.tokens(record.cacheReadTokens))
                                .monospacedDigit()
                                .foregroundStyle(record.cacheReadTokens > 0 ? .primary : .secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 74, ideal: 86)
                        .alignment(.trailing)

                        TableColumn(lang.select("Cache Create", "缓存创建")) { (record: UsageRecord) in
                            if record.showsCacheCreation {
                                Text(ScopeFormat.tokens(record.cacheCreationTokens))
                                    .monospacedDigit()
                                    .foregroundStyle(record.cacheCreationTokens > 0 ? .primary : .secondary)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            } else {
                                Text(verbatim: "N/A")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                        .width(min: 78, ideal: 88)
                        .alignment(.trailing)

                        TableColumn(lang.select("Total", "总量")) { (record: UsageRecord) in
                            Text(ScopeFormat.tokens(record.totalTokens))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 72, ideal: 86)
                        .alignment(.trailing)

                        TableColumn(lang.select("Cost", "费用")) { (record: UsageRecord) in
                            Text(DecimalFormatting.currency(record.estimatedCost))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 72, ideal: 82)
                        .alignment(.trailing)
                    }
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, ScopeMetrics.pageHorizontalPadding)
        .padding(.vertical, ScopeMetrics.pageVerticalPadding)
    }

    private func rowCountSummary(total: Int, shown: Int, isCapped: Bool) -> String {
        if isCapped {
            return lang.select(
                "Showing the newest \(ScopeFormat.tokens(shown)) of \(ScopeFormat.tokens(total))",
                "显示最新 \(ScopeFormat.tokens(shown)) 条，共 \(ScopeFormat.tokens(total)) 条"
            )
        }
        return lang.select(
            total == 1 ? "1 row" : "\(ScopeFormat.tokens(total)) rows",
            "共 \(ScopeFormat.tokens(total)) 条"
        )
    }
}
