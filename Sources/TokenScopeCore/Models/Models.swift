import Foundation

public enum ToolKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claudeCode = "ClaudeCode"
    case codeX = "CodeX"
    case hermes = "Hermes"
    case openClaw = "OpenClaw"
    case openCode = "OpenCode"
    /// Both editions: Qoder and Qoder CN (see `QoderEdition`).
    case qoder = "Qoder"
    case zCode = "ZCode"
    case deepSeekHarness = "DeepSeekHarness"
    case antigravity = "Antigravity"
    /// MiniMax Code: the desktop app and the `mcode` CLI.
    case miniMaxCode = "MiniMaxCode"
    /// Kimi Code: the `kimi` CLI and the Kimi desktop app's agent.
    case kimiCode = "KimiCode"
    /// Pi: the `pi` coding agent (pi.dev), `PiUsage`.
    case pi = "Pi"
    /// Strix: the AI penetration-testing agent (usestrix/strix), `StrixUsage`.
    case strix = "Strix"

    /// Names earlier versions stored for a tool that has since been merged into another one. Qoder CN
    /// was a tool of its own (`QoderCN`) until it became an edition of Qoder; rows in the database,
    /// backups and other Macs' sync files still carry that name, so it reads as `.qoder`.
    public static let mergedRawValues: [String: ToolKind] = ["QoderCN": .qoder]

    public init?(rawValue: String) {
        guard let tool = Self.allCases.first(where: { $0.rawValue == rawValue }) ?? Self.mergedRawValues[rawValue] else { return nil }
        self = tool
    }

    public var id: String { rawValue }

    /// Whether this tool reports cache *creation* (write) tokens as a distinct, billed category.
    /// Only Claude Code (Anthropic's API) does: OpenAI-style providers (Codex, Qoder) report cache
    /// *reads* only and have no cache-write concept, and the tools that do carry a cache-write field
    /// (Hermes, OpenCode, ZCode, DeepSeek Harness, …) are fed by providers that leave it 0 — DeepSeek
    /// has no cache-write charge. So for every tool except Claude Code a 0 means "not reported", not
    /// "measured zero" — the UI shows "N/A" instead of a misleading 0. A genuine non-zero is still
    /// shown (see `UsageRecord.showsCacheCreation`).
    public var reportsCacheCreation: Bool {
        self == .claudeCode
    }
}

public enum TimeRange: String, Codable, CaseIterable, Identifiable, Sendable {
    case today = "今日"
    case week = "本周"
    case month = "本月"
    case all = "全部"

    public var id: String { rawValue }

    public func contains(_ date: Date, calendar: Calendar = .current, now: Date = Date()) -> Bool {
        switch self {
        case .today:
            return calendar.isDate(date, inSameDayAs: now)
        case .week:
            return calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear)
        case .month:
            return calendar.isDate(date, equalTo: now, toGranularity: .month)
        case .all:
            return true
        }
    }
}

/// How often the app automatically refreshes usage data when auto-refresh is enabled.
///
/// The `rawValue`s are stable preference keys persisted to `UserDefaults` (NOT display strings —
/// unlike the Chinese-keyed enums elsewhere), so they must not change once shipped; the localized
/// label comes from `displayName(_:)`. Cases are declared longest-interval first, so the pickers list
/// them longest first. The hour-long ones (3h and up) are for WebDAV sync only
/// (`WebDAVSyncSettings.intervals`); auto-refresh offers `autoRefreshIntervals`.
///
/// `.realtime` is just the most frequent option — a one-second poll. Because every refresh is
/// incremental (each adapter resumes from a byte-offset / timestamp cursor and reads only newly
/// appended log data), polling once a second is cheap, and overlapping ticks are skipped while a
/// refresh is still in flight.
public enum RefreshInterval: String, Codable, CaseIterable, Identifiable, Sendable {
    case twentyFourHours = "24h"
    case twelveHours = "12h"
    case fiveHours = "5h"
    case threeHours = "3h"
    case oneHour = "1h"
    case thirtyMinutes = "30m"
    case tenMinutes = "10m"
    case fiveMinutes = "5m"
    case oneMinute = "1m"
    case thirtySeconds = "30s"
    case tenSeconds = "10s"
    case fiveSeconds = "5s"
    case realtime = "realtime"

    public var id: String { rawValue }

    /// Seconds to wait between automatic refreshes.
    public var seconds: TimeInterval {
        switch self {
        case .twentyFourHours: return 86_400
        case .twelveHours: return 43_200
        case .fiveHours: return 18_000
        case .threeHours: return 10_800
        case .oneHour: return 3600
        case .thirtyMinutes: return 1800
        case .tenMinutes: return 600
        case .fiveMinutes: return 300
        case .oneMinute: return 60
        case .thirtySeconds: return 30
        case .tenSeconds: return 10
        case .fiveSeconds: return 5
        case .realtime: return 1
        }
    }

    /// The cadences auto-refresh offers, 1h → real-time. Reading local logs is cheap and incremental,
    /// so the hour-long ones are left to sync.
    public static let autoRefreshIntervals: [RefreshInterval] = [
        .oneHour, .thirtyMinutes, .tenMinutes, .fiveMinutes, .oneMinute, .thirtySeconds, .tenSeconds, .fiveSeconds, .realtime
    ]
}

public struct CustomDateRange: Codable, Equatable, Hashable, Sendable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        if start <= end {
            self.start = start
            self.end = end
        } else {
            self.start = end
            self.end = start
        }
    }

    public func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let startOfDay = calendar.startOfDay(for: start)
        let endOfDay = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: end) ?? end
        return date >= startOfDay && date <= endOfDay
    }
}

public enum SyncStatusKind: String, Codable, Sendable {
    case idle
    case syncing
    case success
    case warning
    case failed
}

public struct SyncStatus: Codable, Equatable, Hashable, Sendable {
    public var kind: SyncStatusKind
    public var lastSync: Date?
    public var message: String

    public init(kind: SyncStatusKind = .idle, lastSync: Date? = nil, message: String = "Not synced yet") {
        self.kind = kind
        self.lastSync = lastSync
        self.message = message
    }
}

public struct UsageRecord: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var source: ToolKind
    public var accountId: String
    public var apiKeyHash: String
    public var model: String
    public var timestamp: Date
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheTokens: Int
    /// The portion of `cacheTokens` that is cache *creation* (a.k.a. cache write). The remainder
    /// is cache read (`cacheReadTokens`). Tracked separately so the UI can report cache creation.
    public var cacheCreationTokens: Int
    public var totalTokens: Int
    public var estimatedCost: Decimal
    public var requestId: String?
    public var dedupeKey: String
    public var rawSource: String

    /// Cache read tokens = total cache minus the cache-creation portion.
    public var cacheReadTokens: Int { max(0, cacheTokens - cacheCreationTokens) }

    /// Whether the cache-creation count is meaningful enough to render as a number rather than
    /// "N/A". Tools that report cache creation (Claude Code) always show their value, including a
    /// genuine 0; for every other tool a 0 means "not reported" and renders as "N/A", while a real
    /// non-zero (e.g. a future Anthropic-backed run routed through another tool) is still shown.
    public var showsCacheCreation: Bool {
        source.reportsCacheCreation || cacheCreationTokens > 0
    }

    public init(
        id: UUID = UUID(),
        source: ToolKind,
        accountId: String,
        apiKeyHash: String,
        model: String,
        timestamp: Date,
        inputTokens: Int,
        outputTokens: Int,
        cacheTokens: Int,
        cacheCreationTokens: Int = 0,
        estimatedCost: Decimal = 0,
        requestId: String? = nil,
        dedupeKey: String? = nil,
        rawSource: String
    ) {
        self.id = id
        self.source = source
        self.accountId = accountId
        self.apiKeyHash = apiKeyHash
        self.model = model
        self.timestamp = timestamp
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheTokens = cacheTokens
        self.cacheCreationTokens = min(max(0, cacheCreationTokens), cacheTokens)
        self.totalTokens = inputTokens + outputTokens + cacheTokens
        self.estimatedCost = estimatedCost
        self.requestId = requestId
        self.rawSource = rawSource
        self.dedupeKey = dedupeKey ?? Dedupe.makeKey(source: source, requestId: requestId, timestamp: timestamp, model: model, inputTokens: inputTokens, outputTokens: outputTokens, cacheTokens: cacheTokens, rawSource: rawSource)
    }
}

public struct UsageSource: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var tool: ToolKind
    public var name: String
    public var accountId: String
    public var apiKeyIdentity: String
    public var localLogPath: String
    public var isEnabled: Bool
    public var syncStatus: SyncStatus

    public init(id: UUID = UUID(), tool: ToolKind, name: String, accountId: String, apiKeyIdentity: String, localLogPath: String = "", isEnabled: Bool = true, syncStatus: SyncStatus = SyncStatus()) {
        self.id = id
        self.tool = tool
        self.name = name
        self.accountId = accountId
        self.apiKeyIdentity = apiKeyIdentity
        self.localLogPath = localLogPath
        self.isEnabled = isEnabled
        self.syncStatus = syncStatus
    }
}

public struct Account: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var tool: ToolKind
    public var displayName: String
}

public struct APIKeyIdentity: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var accountId: String
    public var maskedValue: String
    public var createdAt: Date
}

public struct ModelPricing: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(tool.rawValue)::\(model)" }
    public var tool: ToolKind
    public var model: String
    public var inputPerMillion: Decimal
    public var outputPerMillion: Decimal
    public var cachePerMillion: Decimal

    public init(tool: ToolKind, model: String, inputPerMillion: Decimal, outputPerMillion: Decimal, cachePerMillion: Decimal) {
        self.tool = tool
        self.model = model
        self.inputPerMillion = inputPerMillion
        self.outputPerMillion = outputPerMillion
        self.cachePerMillion = cachePerMillion
    }
}

public enum BudgetPeriod: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily = "每日"
    case weekly = "每周"
    case monthly = "每月"
    public var id: String { rawValue }
}

public enum BudgetAlertLevel: String, Codable, Sendable {
    case normal
    case warning
    case exceeded
}

public enum BudgetProgressMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case tokens = "Tokens"
    case cost = "费用"
    public var id: String { rawValue }
}

public struct BudgetRule: Identifiable, Codable, Hashable, Sendable {
    public var id: BudgetPeriod { period }
    public var period: BudgetPeriod
    public var tokenLimit: Int
    public var costLimit: Decimal

    public init(period: BudgetPeriod, tokenLimit: Int, costLimit: Decimal) {
        self.period = period
        self.tokenLimit = tokenLimit
        self.costLimit = costLimit
    }
}

public struct AggregatedUsage: Codable, Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheTokens: Int
    /// Cache-creation (write) portion of `cacheTokens`.
    public var cacheCreationTokens: Int
    public var totalTokens: Int
    public var estimatedCost: Decimal
    /// Number of usage records (≈ API requests) covered by this aggregate.
    public var requestCount: Int

    public var billableTokens: Int {
        inputTokens + outputTokens
    }

    /// Cache read portion = total cache minus the cache-creation portion.
    public var cacheReadTokens: Int { max(0, cacheTokens - cacheCreationTokens) }

    public var cacheHitRate: Double {
        let denominator = inputTokens + cacheTokens
        guard denominator > 0 else { return 0 }
        return Double(cacheTokens) / Double(denominator)
    }

    public init(inputTokens: Int = 0, outputTokens: Int = 0, cacheTokens: Int = 0, cacheCreationTokens: Int = 0, totalTokens: Int = 0, estimatedCost: Decimal = 0, requestCount: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheTokens = cacheTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.totalTokens = totalTokens
        self.estimatedCost = estimatedCost
        self.requestCount = requestCount
    }

    /// Counts one record into this aggregate.
    public mutating func add(_ record: UsageRecord) {
        inputTokens += record.inputTokens
        outputTokens += record.outputTokens
        cacheTokens += record.cacheTokens
        cacheCreationTokens += record.cacheCreationTokens
        totalTokens += record.totalTokens
        estimatedCost += record.estimatedCost
        requestCount += 1
    }

    /// Adds another aggregate into this one.
    public mutating func add(_ other: AggregatedUsage) {
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        cacheTokens += other.cacheTokens
        cacheCreationTokens += other.cacheCreationTokens
        totalTokens += other.totalTokens
        estimatedCost += other.estimatedCost
        requestCount += other.requestCount
    }
}

/// One model's usage under the active range and filters, and what each tool that called it
/// contributed. Keyed by the model's display name (`ModelName.display`), so one model spelled
/// differently by different tools (`anthropic/claude-opus-4.7`, `claude-opus-4-7`) is one entry.
public struct ModelUsageBreakdown: Identifiable, Equatable, Sendable {
    public var model: String
    public var usage: AggregatedUsage
    public var tools: [ToolKind: AggregatedUsage]
    /// The names the tools logged for this model, as stored, sorted.
    public var storedNames: [String]
    public var id: String { model }

    public init(model: String, usage: AggregatedUsage, tools: [ToolKind: AggregatedUsage], storedNames: [String]) {
        self.model = model
        self.usage = usage
        self.tools = tools
        self.storedNames = storedNames
    }
}

/// What a share of usage is measured in. The raw value is the Models screen's saved choice
/// (UserDefaults `TokenScopeModelShareMetric`): don't rename a case.
public enum UsageShareMetric: String, CaseIterable, Identifiable, Sendable {
    case tokens
    case cost
    case requests

    public var id: String { rawValue }

    public func value(of usage: AggregatedUsage) -> Double {
        switch self {
        case .tokens: return Double(usage.totalTokens)
        case .cost: return NSDecimalNumber(decimal: usage.estimatedCost).doubleValue
        case .requests: return Double(usage.requestCount)
        }
    }
}

/// One tool's part of a model's (or a chart slice's) usage.
public struct ToolUsageShare: Identifiable, Equatable, Sendable {
    public var tool: ToolKind
    public var usage: AggregatedUsage
    /// The tool's value in the metric, over the whole's; 0 when the whole is 0.
    public var fraction: Double
    public var id: ToolKind { tool }

    public init(tool: ToolKind, usage: AggregatedUsage, fraction: Double) {
        self.tool = tool
        self.usage = usage
        self.fraction = fraction
    }
}

/// One slice of the model share chart: a model, or the models too small to show alone, merged.
public struct ModelShareSlice: Identifiable, Equatable, Sendable {
    /// The model's display name, or `ModelShare.otherSliceID`.
    public var id: String
    /// The models in the slice, largest first: one, or several for the merged slice.
    public var models: [ModelUsageBreakdown]
    public var usage: AggregatedUsage
    public var tools: [ToolKind: AggregatedUsage]
    /// The slice's value in the chart's metric, and its share of the chart's total.
    public var value: Double
    public var fraction: Double
    public var isOther: Bool { id == ModelShare.otherSliceID }

    public init(id: String, models: [ModelUsageBreakdown], usage: AggregatedUsage, tools: [ToolKind: AggregatedUsage], value: Double, fraction: Double) {
        self.id = id
        self.models = models
        self.usage = usage
        self.tools = tools
        self.value = value
        self.fraction = fraction
    }
}

public struct BudgetProgressSnapshot: Identifiable, Equatable, Sendable {
    public var id: BudgetPeriod { rule.period }
    public var rule: BudgetRule
    public var usage: AggregatedUsage
    public var tokenProgress: Double
    public var costProgress: Double
    public var activeProgress: Double

    public init(rule: BudgetRule, usage: AggregatedUsage, mode: BudgetProgressMode) {
        self.rule = rule
        self.usage = usage
        self.tokenProgress = BudgetEngine.tokenProgress(usage: usage, rule: rule)
        self.costProgress = BudgetEngine.costProgress(usage: usage, rule: rule)
        self.activeProgress = BudgetEngine.progress(usage: usage, rule: rule, mode: mode)
    }
}

public struct DashboardSnapshot: Equatable, Sendable {
    public var today: AggregatedUsage
    public var week: AggregatedUsage
    public var month: AggregatedUsage
    public var selected: AggregatedUsage
    public var all: AggregatedUsage
    public var trend: [TrendBucket]
    public var toolGroups: [ToolKind: AggregatedUsage]
    public var recentRecords: [UsageRecord]
    public var budgetRows: [BudgetProgressSnapshot]
    /// Per-model usage under the same range and filters as `selected`, largest first.
    public var modelGroups: [ModelUsageBreakdown]

    public init(today: AggregatedUsage = AggregatedUsage(), week: AggregatedUsage = AggregatedUsage(), month: AggregatedUsage = AggregatedUsage(), selected: AggregatedUsage = AggregatedUsage(), all: AggregatedUsage = AggregatedUsage(), trend: [TrendBucket] = [], toolGroups: [ToolKind: AggregatedUsage] = [:], recentRecords: [UsageRecord] = [], budgetRows: [BudgetProgressSnapshot] = [], modelGroups: [ModelUsageBreakdown] = []) {
        self.today = today
        self.week = week
        self.month = month
        self.selected = selected
        self.all = all
        self.trend = trend
        self.toolGroups = toolGroups
        self.recentRecords = recentRecords
        self.budgetRows = budgetRows
        self.modelGroups = modelGroups
    }
}

public struct TrendBucket: Identifiable, Codable, Hashable, Sendable {
    public var id: String { label }
    public var label: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheTokens: Int
    public var totalTokens: Int
}



public struct WidgetSummary: Codable, Equatable, Sendable {
    public var generatedAt: Date
    public var todayTokens: Int
    public var weekTokens: Int
    public var monthTokens: Int
    public var todayCost: Decimal
    public var weekCost: Decimal
    public var monthCost: Decimal
    public var budgetProgress: Double
    public var toolTotals: [String: Int]
    public var modelTotals: [String: Int]
    public var trend: [TrendBucket]

    public init(generatedAt: Date, todayTokens: Int, weekTokens: Int, monthTokens: Int, todayCost: Decimal, weekCost: Decimal, monthCost: Decimal, budgetProgress: Double, toolTotals: [String : Int], modelTotals: [String : Int], trend: [TrendBucket]) {
        self.generatedAt = generatedAt
        self.todayTokens = todayTokens
        self.weekTokens = weekTokens
        self.monthTokens = monthTokens
        self.todayCost = todayCost
        self.weekCost = weekCost
        self.monthCost = monthCost
        self.budgetProgress = budgetProgress
        self.toolTotals = toolTotals
        self.modelTotals = modelTotals
        self.trend = trend
    }
}
