import SwiftUI
import TokenScopeCore

struct ToolDistributionView: View {
    @Environment(\.appLanguage) private var lang
    let groups: [ToolKind: AggregatedUsage]
    /// When a search / tool filter is hiding all rows, this describes it (e.g. `搜索 “zhang”`) so the
    /// empty state can say "nothing matches the filter" instead of the misleading "no data" message.
    /// `nil` means no filter is active, so an empty `groups` really is "no data in this range".
    var activeFilterSummary: String? = nil
    /// Clears the active search / tool filter; shown as a one-click button in the filtered empty state.
    var onClearFilter: (() -> Void)? = nil
    private static let percentFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    var body: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text(lang.select("Tool Distribution", "工具分布"))
                    .font(.headline)
                if groups.isEmpty {
                    if let activeFilterSummary {
                        ContentUnavailableView {
                            Label(lang.select("No tools match the current filter", "没有符合当前筛选的工具用量"), systemImage: "line.3.horizontal.decrease.circle")
                        } description: {
                            Text(activeFilterSummary)
                        } actions: {
                            if let onClearFilter {
                                Button(lang.select("Clear filter", "清除筛选")) { onClearFilter() }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.neonBlue)
                            }
                        }
                    } else {
                        ContentUnavailableView(lang.select("No tool stats yet", "暂无工具统计"), systemImage: "square.stack.3d.up.slash")
                    }
                } else {
                    ForEach(ToolKind.allCases) { tool in
                        let value = groups[tool]?.totalTokens ?? 0
                        let cacheHitRate = groups[tool]?.cacheHitRate ?? 0
                        let requests = groups[tool]?.requestCount ?? 0
                        let cachePercent = Self.percentFormatter.string(from: NSNumber(value: cacheHitRate)) ?? "0%"
                        HStack {
                            HStack(spacing: 6) {
                                Circle().fill(tool.displayColor).frame(width: 9, height: 9)
                                Text(tool.rawValue)
                            }
                            .frame(width: 110, alignment: .leading)
                            ProgressView(value: Double(value), total: Double(max(groups.values.map(\.totalTokens).max() ?? 1, 1)))
                                .tint(tool.displayColor)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(value)").font(.caption.monospacedDigit())
                                Text(lang.select("Cache \(cachePercent) · \(requests) req", "缓存 \(cachePercent) · \(requests) 次"))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.scopeTextMuted)
                            }
                            .frame(width: 110, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }
}

struct RecentUsageView: View {
    @Environment(\.appLanguage) private var lang
    let records: [UsageRecord]

    var body: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text(lang.select("Recent Detail", "最近明细"))
                    .font(.headline)
                Table(records) {
                    TableColumn(lang.select("Time", "时间")) { Text(TimeFormatting.short($0.timestamp)).monospacedDigit().lineLimit(1) }
                        .width(min: 80, ideal: 88)
                    TableColumn(lang.select("Tool", "工具")) { Text($0.source.rawValue).lineLimit(1) }
                    TableColumn(lang.select("Model", "模型")) { Text(ModelName.display($0.model)).lineLimit(1).minimumScaleFactor(0.7).help($0.model) }
                    TableColumn("Tokens") { Text("\($0.totalTokens)").monospacedDigit() }
                    TableColumn(lang.select("Cost", "费用")) { Text(DecimalFormatting.currency($0.estimatedCost)).monospacedDigit() }
                }
                .frame(minHeight: 170)
            }
        }
    }
}

struct UsageDetailView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @State private var selected: UsageRecord.ID?

    private var filteredRecordsSnapshot: [UsageRecord] {
        Array(store.filteredRecords().prefix(2_000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HeaderBar(title: lang.select("Usage Detail", "用量明细"), subtitle: lang.select("Filter and search by tool, account, API Key identity, model", "按工具、账号、API Key 标识、模型筛选和搜索"))
            RangeFilterBar()
            GlassPanel {
                Table(filteredRecordsSnapshot, selection: $selected) {
                    // A table takes at most ten columns at one level, hence the groups.
                    Group {
                        TableColumn(lang.select("Time", "时间")) { (record: UsageRecord) in Text(TimeFormatting.full(record.timestamp)).monospacedDigit().lineLimit(1) }
                            .width(min: 132, ideal: 142)
                        TableColumn(lang.select("Tool", "工具")) { (record: UsageRecord) in Text(record.source.rawValue) }
                        TableColumn(lang.select("Account", "账号")) { (record: UsageRecord) in Text(record.accountId).lineLimit(1).minimumScaleFactor(0.75) }
                        TableColumn("API Key") { (record: UsageRecord) in Text(record.apiKeyHash).lineLimit(1).minimumScaleFactor(0.75) }
                        TableColumn(lang.select("Model", "模型")) { (record: UsageRecord) in Text(ModelName.display(record.model)).lineLimit(1).minimumScaleFactor(0.75).help(record.model) }
                    }
                    Group {
                        TableColumn(lang.select("Input", "输入")) { (record: UsageRecord) in Text("\(record.inputTokens)").monospacedDigit() }
                        TableColumn(lang.select("Output", "输出")) { (record: UsageRecord) in Text("\(record.outputTokens)").monospacedDigit() }
                        TableColumn(lang.select("Cache Read", "缓存读取")) { (record: UsageRecord) in Text("\(record.cacheReadTokens)").monospacedDigit().foregroundStyle(record.cacheReadTokens > 0 ? Color.neonBlue : Color.scopeTextMuted) }
                        TableColumn(lang.select("Cache Create", "缓存创建")) { (record: UsageRecord) in
                            if record.showsCacheCreation {
                                Text("\(record.cacheCreationTokens)").monospacedDigit().foregroundStyle(record.cacheCreationTokens > 0 ? Color.neonPurple : Color.scopeTextMuted)
                            } else {
                                Text(verbatim: "N/A").monospacedDigit().foregroundStyle(Color.scopeTextMuted)
                            }
                        }
                        TableColumn(lang.select("Total", "总量")) { (record: UsageRecord) in Text("\(record.totalTokens)").monospacedDigit() }
                        TableColumn(lang.select("Cost", "费用")) { (record: UsageRecord) in Text(DecimalFormatting.currency(record.estimatedCost)).monospacedDigit() }
                    }
                }
                .frame(minHeight: 480)
            }
        }
    }
}
