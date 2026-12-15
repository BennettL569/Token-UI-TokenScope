import Foundation

public enum PricingEngine {
    public static func estimate(record: UsageRecord, pricing: [ModelPricing]) -> Decimal {
        let match = matchingPricing(for: record, in: pricing) ?? fallbackPricing(for: record)
        return estimate(inputTokens: record.inputTokens, outputTokens: record.outputTokens, cacheTokens: record.cacheTokens, pricing: match)
    }

    /// The row that prices `record`: its tool and model, else the first row for the model under any
    /// tool. `nil` means the record is priced by `fallbackPricing`.
    public static func matchingPricing(for record: UsageRecord, in pricing: [ModelPricing]) -> ModelPricing? {
        pricing.first { $0.tool == record.source && $0.model == record.model }
            ?? pricing.first { $0.model == record.model }
    }

    /// $3 / $15 / $0.30 per million, for a model that has no pricing row.
    public static func fallbackPricing(for record: UsageRecord) -> ModelPricing {
        ModelPricing(tool: record.source, model: record.model, inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3)
    }

    public static func estimate(inputTokens: Int, outputTokens: Int, cacheTokens: Int, pricing: ModelPricing) -> Decimal {
        let million = Decimal(1_000_000)
        return Decimal(inputTokens) / million * pricing.inputPerMillion
            + Decimal(outputTokens) / million * pricing.outputPerMillion
            + Decimal(cacheTokens) / million * pricing.cachePerMillion
    }
}

public enum BudgetEngine {
    public static func progress(usage: AggregatedUsage, rule: BudgetRule, mode: BudgetProgressMode) -> Double {
        switch mode {
        case .tokens:
            return tokenProgress(usage: usage, rule: rule)
        case .cost:
            return costProgress(usage: usage, rule: rule)
        }
    }

    public static func progress(usage: AggregatedUsage, rule: BudgetRule) -> Double {
        max(tokenProgress(usage: usage, rule: rule), costProgress(usage: usage, rule: rule))
    }

    public static func tokenProgress(usage: AggregatedUsage, rule: BudgetRule) -> Double {
        rule.tokenLimit > 0 ? Double(usage.totalTokens) / Double(rule.tokenLimit) : 0
    }

    public static func costProgress(usage: AggregatedUsage, rule: BudgetRule) -> Double {
        let costLimit = NSDecimalNumber(decimal: rule.costLimit).doubleValue
        return costLimit > 0 ? NSDecimalNumber(decimal: usage.estimatedCost).doubleValue / costLimit : 0
    }

    public static func alertLevel(progress: Double) -> BudgetAlertLevel {
        if progress >= 1 { return .exceeded }
        if progress >= 0.8 { return .warning }
        return .normal
    }
}

public enum AggregationEngine {
    private static func filteredRecords(records: [UsageRecord], range: TimeRange, customRange: CustomDateRange?, now: Date, calendar: Calendar) -> [UsageRecord] {
        if let customRange {
            // Precompute the [startOfDay(start), 23:59:59(end)] bounds once instead of letting
            // `CustomDateRange.contains` recompute them for every record — the trend recompute
            // (triggered on every custom-date change) walks the whole record set here.
            let start = calendar.startOfDay(for: customRange.start)
            let end = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: customRange.end) ?? customRange.end
            return records.filter { $0.timestamp >= start && $0.timestamp <= end }
        }
        return records.filter { range.contains($0.timestamp, calendar: calendar, now: now) }
    }

    public static func aggregate(records: [UsageRecord], range: TimeRange, now: Date = Date(), calendar: Calendar = .current) -> AggregatedUsage {
        aggregate(records: records, range: range, customRange: nil, now: now, calendar: calendar)
    }

    public static func aggregate(records: [UsageRecord], range: TimeRange, customRange: CustomDateRange?, now: Date = Date(), calendar: Calendar = .current) -> AggregatedUsage {
        filteredRecords(records: records, range: range, customRange: customRange, now: now, calendar: calendar).reduce(into: AggregatedUsage()) { partial, record in
            partial.inputTokens += record.inputTokens
            partial.outputTokens += record.outputTokens
            partial.cacheTokens += record.cacheTokens
            partial.cacheCreationTokens += record.cacheCreationTokens
            partial.totalTokens += record.totalTokens
            partial.estimatedCost += record.estimatedCost
            partial.requestCount += 1
        }
    }

    public static func groupByTool(records: [UsageRecord], range: TimeRange, now: Date = Date(), calendar: Calendar = .current) -> [ToolKind: AggregatedUsage] {
        groupByTool(records: records, range: range, customRange: nil, now: now, calendar: calendar)
    }

    public static func groupByTool(records: [UsageRecord], range: TimeRange, customRange: CustomDateRange?, now: Date = Date(), calendar: Calendar = .current) -> [ToolKind: AggregatedUsage] {
        Dictionary(grouping: filteredRecords(records: records, range: range, customRange: customRange, now: now, calendar: calendar), by: \.source)
            .mapValues { aggregate(records: $0, range: .all, now: now, calendar: calendar) }
    }

    public static func groupByModel(records: [UsageRecord], range: TimeRange, now: Date = Date(), calendar: Calendar = .current) -> [String: AggregatedUsage] {
        groupByModel(records: records, range: range, customRange: nil, now: now, calendar: calendar)
    }

    /// Keyed by the model's display name (`ModelName.display`), so one model spelled differently by
    /// different tools is one group.
    public static func groupByModel(records: [UsageRecord], range: TimeRange, customRange: CustomDateRange?, now: Date = Date(), calendar: Calendar = .current) -> [String: AggregatedUsage] {
        Dictionary(grouping: filteredRecords(records: records, range: range, customRange: customRange, now: now, calendar: calendar)) { ModelName.display($0.model) }
            .mapValues { aggregate(records: $0, range: .all, now: now, calendar: calendar) }
    }

    /// Per-model usage in the range, each with what every tool that called the model contributed,
    /// largest (by total tokens) first. Models are keyed by `ModelName.display`.
    public static func modelBreakdown(records: [UsageRecord], range: TimeRange, customRange: CustomDateRange? = nil, now: Date = Date(), calendar: Calendar = .current) -> [ModelUsageBreakdown] {
        var builder = ModelBreakdownBuilder()
        for record in filteredRecords(records: records, range: range, customRange: customRange, now: now, calendar: calendar) {
            builder.add(record)
        }
        return builder.build()
    }

    public static func trend(records: [UsageRecord], range: TimeRange, now: Date = Date(), calendar: Calendar = .current) -> [TrendBucket] {
        trend(records: records, range: range, customRange: nil, now: now, calendar: calendar)
    }

    public static func trend(records: [UsageRecord], range: TimeRange, customRange: CustomDateRange?, now: Date = Date(), calendar: Calendar = .current) -> [TrendBucket] {
        let filtered = filteredRecords(records: records, range: range, customRange: customRange, now: now, calendar: calendar)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        if let customRange {
            let dayCount = calendar.dateComponents([.day], from: calendar.startOfDay(for: customRange.start), to: calendar.startOfDay(for: customRange.end)).day ?? 0
            formatter.dateFormat = dayCount <= 1 ? "HH:00" : dayCount <= 92 ? "MM-dd" : "yyyy-MM"
            let component: Calendar.Component = dayCount <= 1 ? .hour : dayCount <= 92 ? .day : .month
            return buckets(filtered, component: component, formatter: formatter, calendar: calendar)
        }
        switch range {
        case .today:
            formatter.dateFormat = "HH:00"
            return buckets(filtered, component: .hour, formatter: formatter, calendar: calendar)
        case .week, .month:
            formatter.dateFormat = "MM-dd"
            return buckets(filtered, component: .day, formatter: formatter, calendar: calendar)
        case .all:
            formatter.dateFormat = "yyyy-MM"
            return buckets(filtered, component: .month, formatter: formatter, calendar: calendar)
        }
    }

    private static func buckets(_ records: [UsageRecord], component: Calendar.Component, formatter: DateFormatter, calendar: Calendar) -> [TrendBucket] {
        let grouped = Dictionary(grouping: records) { record in
            calendar.dateInterval(of: component, for: record.timestamp)?.start ?? record.timestamp
        }
        return grouped.keys.sorted().map { date in
            let rows = grouped[date] ?? []
            let agg = aggregate(records: rows, range: .all, calendar: calendar)
            return TrendBucket(label: formatter.string(from: date), inputTokens: agg.inputTokens, outputTokens: agg.outputTokens, cacheTokens: agg.cacheTokens, totalTokens: agg.totalTokens)
        }
    }
}

/// Accumulates records into `ModelUsageBreakdown`s in one pass. A stored model name is resolved to
/// its display name once, not once per record.
public struct ModelBreakdownBuilder: Sendable {
    private struct Entry: Sendable {
        var model: String
        var usage = AggregatedUsage()
        var tools: [ToolKind: AggregatedUsage] = [:]
        var storedNames: [String] = []
    }

    private var indexByStoredName: [String: Int] = [:]
    private var indexByModel: [String: Int] = [:]
    private var entries: [Entry] = []

    public init() {}

    public mutating func add(_ record: UsageRecord) {
        let index: Int
        if let known = indexByStoredName[record.model] {
            index = known
        } else {
            let model = ModelName.display(record.model)
            if let existing = indexByModel[model] {
                index = existing
            } else {
                index = entries.count
                entries.append(Entry(model: model))
                indexByModel[model] = index
            }
            entries[index].storedNames.append(record.model)
            indexByStoredName[record.model] = index
        }
        entries[index].usage.add(record)
        entries[index].tools[record.source, default: AggregatedUsage()].add(record)
    }

    /// Largest total first; equal totals by name, so the order is stable.
    public func build() -> [ModelUsageBreakdown] {
        entries
            .map { ModelUsageBreakdown(model: $0.model, usage: $0.usage, tools: $0.tools, storedNames: $0.storedNames.sorted()) }
            .sorted { lhs, rhs in
                lhs.usage.totalTokens != rhs.usage.totalTokens ? lhs.usage.totalTokens > rhs.usage.totalTokens : lhs.model < rhs.model
            }
    }
}

/// Shares of usage by model, for the model statistics chart and list.
public enum ModelShare {
    /// The merged slice's id. It starts with a control character, so no model name equals it.
    public static let otherSliceID = "\u{1}other"

    /// The models ordered by `metric`, largest first; equal values by name.
    public static func ranked(_ groups: [ModelUsageBreakdown], by metric: UsageShareMetric) -> [ModelUsageBreakdown] {
        groups
            .map { (group: $0, value: metric.value(of: $0.usage)) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.group.model < $1.group.model }
            .map(\.group)
    }

    /// The chart's slices: the models whose value in `metric` is positive, largest first, at most
    /// `maxSlices` in all. When there are more, the largest `maxSlices - 1` keep a slice and the rest
    /// share one merged slice (`otherSliceID`), last. Fractions are of the total of every model.
    public static func slices(_ groups: [ModelUsageBreakdown], metric: UsageShareMetric, maxSlices: Int) -> [ModelShareSlice] {
        let positive = ranked(groups, by: metric).filter { metric.value(of: $0.usage) > 0 }
        let total = positive.reduce(0) { $0 + metric.value(of: $1.usage) }
        guard total > 0, maxSlices > 0 else { return [] }
        let ownSliceCount = positive.count <= maxSlices ? positive.count : max(0, maxSlices - 1)
        var result = positive.prefix(ownSliceCount).map { group -> ModelShareSlice in
            let value = metric.value(of: group.usage)
            return ModelShareSlice(id: group.model, models: [group], usage: group.usage, tools: group.tools, value: value, fraction: value / total)
        }
        let rest = Array(positive.dropFirst(ownSliceCount))
        if !rest.isEmpty {
            var usage = AggregatedUsage()
            var tools: [ToolKind: AggregatedUsage] = [:]
            for group in rest {
                usage.add(group.usage)
                for (tool, toolUsage) in group.tools {
                    tools[tool, default: AggregatedUsage()].add(toolUsage)
                }
            }
            let value = rest.reduce(0) { $0 + metric.value(of: $1.usage) }
            result.append(ModelShareSlice(id: otherSliceID, models: rest, usage: usage, tools: tools, value: value, fraction: value / total))
        }
        return result
    }

    /// The slice under `point` in a ring of `slices` drawn clockwise from 12 o'clock, as Swift Charts
    /// draws `SectorMark`s, between `innerRadius` and `outerRadius` around `center` (view coordinates,
    /// y down). Nil in the hole, outside the ring, or when there are no slices.
    public static func slice(at point: CGPoint, center: CGPoint, innerRadius: Double, outerRadius: Double, in slices: [ModelShareSlice]) -> ModelShareSlice? {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let distance = (dx * dx + dy * dy).squareRoot()
        guard !slices.isEmpty, distance >= innerRadius, distance <= outerRadius else { return nil }
        // 0 at 12 o'clock, growing clockwise (y grows downwards).
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * Double.pi }
        let position = angle / (2 * Double.pi)
        var end = 0.0
        for slice in slices {
            end += slice.fraction
            if position < end { return slice }
        }
        return slices.last
    }

    /// Each tool's part of `tools` in `metric`, largest first (ties in `ToolKind` order); tools with
    /// no value in the metric are left out.
    public static func toolShares(_ tools: [ToolKind: AggregatedUsage], metric: UsageShareMetric) -> [ToolUsageShare] {
        let total = tools.values.reduce(0) { $0 + metric.value(of: $1) }
        guard total > 0 else { return [] }
        let order = Dictionary(uniqueKeysWithValues: ToolKind.allCases.enumerated().map { ($0.element, $0.offset) })
        return tools
            .filter { metric.value(of: $0.value) > 0 }
            .map { ToolUsageShare(tool: $0.key, usage: $0.value, fraction: metric.value(of: $0.value) / total) }
            .sorted { lhs, rhs in
                lhs.fraction != rhs.fraction ? lhs.fraction > rhs.fraction : (order[lhs.tool] ?? 0) < (order[rhs.tool] ?? 0)
            }
    }
}
