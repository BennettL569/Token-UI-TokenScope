import Foundation

public actor UsageRepository {
    private var recordsByDedupeKey: [String: UsageRecord] = [:]

    public init(records: [UsageRecord] = []) {
        for record in records {
            recordsByDedupeKey[record.dedupeKey] = record
        }
    }

    public func upsert(_ records: [UsageRecord]) {
        for record in records {
            recordsByDedupeKey[record.dedupeKey] = record
        }
    }

    public func all() -> [UsageRecord] {
        recordsByDedupeKey.values.sorted { $0.timestamp > $1.timestamp }
    }

    public func clear() {
        recordsByDedupeKey.removeAll()
    }
}

// `@unchecked Sendable`: the store is a main-thread-confined UI hub. Its mutable `@Published`
// state is only read/written on the main thread; the only background work (the dashboard
// aggregation) reads an immutable Sendable input snapshot and applies its result back on main.
public final class UsageStore: ObservableObject, @unchecked Sendable {
    @Published public private(set) var records: [UsageRecord] = []
    @Published public private(set) var dashboardSnapshot = DashboardSnapshot()
    @Published public var sources: [UsageSource]
    @Published public var pricing: [ModelPricing]
    @Published public var budgets: [BudgetRule] {
        didSet { scheduleDashboardRebuild() }
    }
    @Published public var selectedRange: TimeRange = .today {
        didSet { scheduleDashboardRebuild() }
    }
    @Published public var usesCustomDateRange = false {
        didSet { scheduleDashboardRebuild() }
    }
    @Published public var customDateRange: CustomDateRange {
        didSet { scheduleDashboardRebuild() }
    }
    @Published public var searchText: String = "" {
        didSet { scheduleDashboardRebuild() }
    }
    @Published public var selectedTool: ToolKind? {
        didSet { scheduleDashboardRebuild() }
    }
    @Published public var errorMessage: String?
    @Published public var isRefreshing = false
    @Published public var menuBarShowsCost = false
    /// UI language. Defaults to English; the choice is persisted to `UserDefaults` and applied
    /// live (every view observing the store re-renders when it changes).
    @Published public var language: AppLanguage {
        didSet {
            guard oldValue != language else { return }
            UserDefaults.standard.set(language.rawValue, forKey: Self.languageDefaultsKey)
        }
    }
    @Published public var refreshProgress: String = ""
    @Published public var budgetProgressMode: BudgetProgressMode = .tokens {
        didSet { scheduleDashboardRebuild() }
    }
    /// Whether the app refreshes usage data on a timer. Off by default. Persisted to `UserDefaults`;
    /// toggling it starts or stops the auto-refresh loop.
    @Published public var autoRefreshEnabled: Bool {
        didSet {
            guard oldValue != autoRefreshEnabled else { return }
            UserDefaults.standard.set(autoRefreshEnabled, forKey: Self.autoRefreshEnabledDefaultsKey)
            restartAutoRefreshTimer()
        }
    }
    /// How often auto-refresh runs (when enabled). Persisted to `UserDefaults`; changing it restarts
    /// the loop with the new cadence.
    @Published public var autoRefreshInterval: RefreshInterval {
        didSet {
            guard oldValue != autoRefreshInterval else { return }
            UserDefaults.standard.set(autoRefreshInterval.rawValue, forKey: Self.autoRefreshIntervalDefaultsKey)
            if autoRefreshEnabled { restartAutoRefreshTimer() }
        }
    }

    /// WebDAV sync preferences. Persisted to `UserDefaults`; changing them restarts the auto-sync loop.
    @Published public var syncSettings: WebDAVSyncSettings {
        didSet {
            guard oldValue != syncSettings else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(syncSettings), forKey: Self.syncSettingsDefaultsKey)
            restartAutoSyncTimer()
        }
    }
    @Published public private(set) var isSyncing = false
    /// The outcome of the latest sync (or connection test), in the language it ran in.
    @Published public private(set) var syncMessage: String?
    @Published public private(set) var syncFailed = false

    private let repository: PersistentUsageRepository
    private let registry: AdapterRegistry
    /// Where each refresh writes the widget summary; nil skips it (tests, so they never overwrite
    /// the real widget's data).
    private let widgetSummaryURL: URL?

    /// The running auto-refresh loop, if any. A single repeating `Task` that sleeps for the chosen
    /// interval then runs an incremental `refreshAll()`. Restarting cancels the old one first, so
    /// there is never more than one in flight.
    private var autoRefreshTask: Task<Void, Never>?
    /// The running auto-sync loop, if any.
    private var autoSyncTask: Task<Void, Never>?
    /// When the latest sync (automatic or manual) started; the auto-sync loop counts its interval from it.
    private var lastSyncStarted: Date?
    /// How often the auto-sync loop looks at the clock (see `restartAutoSyncTimer`).
    static let autoSyncCheckSeconds: TimeInterval = 300

    static let syncSettingsDefaultsKey = "TokenScopeWebDAVSync"
    static let syncPasswordAccount = "webdav-sync"
    static let languageDefaultsKey = "TokenScopeLanguage"
    static let autoRefreshEnabledDefaultsKey = "TokenScopeAutoRefreshEnabled"
    static let autoRefreshIntervalDefaultsKey = "TokenScopeAutoRefreshInterval"
    /// Bumped whenever token parsing changes in a way that makes previously-imported records
    /// wrong. On launch, a stored value behind this triggers a one-time full reparse so the fix
    /// reaches historical data (incremental sync alone only re-reads newly appended log bytes).
    /// v2: Claude cache-creation double-count fixed; Codex cached/reasoning tokens de-duplicated.
    /// v3: record the cache-creation (write) portion of cache tokens separately.
    /// v4: Codex records carry the real model (e.g. gpt-5.5) read from the turn's `turn_context`
    ///     event instead of a hardcoded "codex".
    /// v5: Qoder / Qoder CN records carry the real model name (e.g. Qwen3.7-Max, GLM-5.2) resolved
    ///     from chat_record / chat_session and the app bundle's alias catalog, instead of "qoder".
    ///     Bumping triggers a one-time reparse so existing rows pick up the real model names.
    ///
    /// Reserve a parser bump for changes to how EXISTING data is parsed — it runs a full rebuild,
    /// which is heavy on large logs. A brand-new tool does NOT need one: it is picked up by the
    /// cheap incremental sync below (see `knownToolsDefaultsKey`).
    static let parserVersion = 5
    static let parserVersionDefaultsKey = "TokenScopeParserVersion"
    /// Tracks which tools have been seen so a newly added tool (e.g. ZCode) is picked up with a
    /// cheap incremental sync on launch, instead of the heavy full rebuild a parser bump performs.
    static let knownToolsDefaultsKey = "TokenScopeKnownTools"
    /// The newest catalog version (`pricingCatalogByVersion`); add a version there when the catalog gains
    /// rows. The fresh-install seed only runs on an empty table, so on the first launch behind a new
    /// version the rows it added are merged in when the table lacks them (rows the user already has are
    /// never touched), and rows still at a superseded default get the corrected value. Only once per
    /// version, so a row deleted afterwards stays deleted.
    static let pricingCatalogVersion = pricingCatalogByVersion.map(\.version).max() ?? 0
    static let pricingCatalogVersionDefaultsKey = "TokenScopePricingCatalogVersion"
    /// Tools whose default rows `toolsSeededWhenFirstSeen` has already merged, saved right after the
    /// merge so a row deleted later in the same launch isn't merged back on the next one.
    static let pricingSeededToolsDefaultsKey = "TokenScopePricingSeededTools"
    /// The models that had a pricing row at the end of the last launch; see
    /// `repriceFallbackPricedRecords(previouslyPricedModels:)`.
    static let pricedModelsDefaultsKey = "TokenScopePricedModels"
    /// Set once the one-time repair of imported fallback costs has run (v1.1.21): records imported
    /// after their model was priced kept their exporter's fallback cost, and the regular pass only
    /// looks at newly priced models.
    static let importedFallbackRepairDefaultsKey = "TokenScopeImportedFallbackRepaired"
    /// Set once `removeStoredCodexForkCopies()` has run: the parser used to count the copies of a
    /// parent's turns that open a forked Codex session's log.
    static let codexForkCopiesRemovedDefaultsKey = "TokenScopeCodexForkCopiesRemoved"

    /// Localizes an inline English/Chinese pair for the current `language`.
    public func L(_ english: String, _ chinese: String) -> String {
        language.select(english, chinese)
    }

    /// Monotonic id for the latest scheduled dashboard rebuild. Filter changes (range / custom
    /// date / search / tool / budget) run the heavy aggregation off the main thread; only the
    /// newest generation's result is published, so superseded results are discarded. Walking the
    /// full record set therefore never blocks the UI, no matter how large the dataset is.
    private var rebuildGeneration = 0

    /// Serial queue for pricing/budget persistence. The pricing and budget tables are
    /// edited via SwiftUI bindings that fire on every keystroke; writing them through this
    /// queue keeps the SQLite work off the main thread while still serializing writes so the
    /// last edit wins. The repository itself is internally locked and Sendable.
    private let writeQueue = DispatchQueue(label: "com.tokenscope.repository-write", qos: .utility)

    public init(repository: PersistentUsageRepository = PersistentUsageRepository(), registry: AdapterRegistry = AdapterRegistry(), widgetSummaryURL: URL? = WidgetSummaryStore.defaultURL()) {
        self.repository = repository
        self.registry = registry
        self.widgetSummaryURL = widgetSummaryURL
        self.language = UserDefaults.standard.string(forKey: Self.languageDefaultsKey).flatMap(AppLanguage.init(rawValue:)) ?? .english
        self.autoRefreshEnabled = UserDefaults.standard.bool(forKey: Self.autoRefreshEnabledDefaultsKey)
        self.autoRefreshInterval = UserDefaults.standard.string(forKey: Self.autoRefreshIntervalDefaultsKey).flatMap(RefreshInterval.init(rawValue:)).flatMap { RefreshInterval.autoRefreshIntervals.contains($0) ? $0 : nil } ?? .oneMinute
        self.syncSettings = UserDefaults.standard.data(forKey: Self.syncSettingsDefaultsKey).flatMap { try? JSONDecoder().decode(WebDAVSyncSettings.self, from: $0) } ?? WebDAVSyncSettings()
        self.sources = Self.defaultSources()
        let calendar = Calendar.current
        let now = Date()
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: now) ?? now
        self.customDateRange = CustomDateRange(start: sevenDaysAgo, end: now)
        let persistedPricing = repository.loadPricing()
        if persistedPricing.isEmpty {
            let defaults = Self.defaultPricing()
            self.pricing = defaults
            repository.savePricing(defaults)
        } else {
            self.pricing = persistedPricing
        }
        let persistedBudgets = repository.loadBudgets()
        if persistedBudgets.isEmpty {
            let defaults = Self.defaultBudgets()
            self.budgets = defaults
            repository.saveBudgets(defaults)
        } else {
            self.budgets = Self.orderedBudgets(persistedBudgets)
        }
        self.records = repository.all()
        rebuildDashboardSnapshot()
        restartAutoRefreshTimer()
        restartAutoSyncTimer()
    }

    deinit {
        autoRefreshTask?.cancel()
        autoSyncTask?.cancel()
    }

    /// (Re)starts the auto-refresh loop to match the current `autoRefreshEnabled` / `autoRefreshInterval`,
    /// or stops it when disabled. The loop sleeps for the interval and then runs an incremental
    /// `refreshAll()`; a tick is skipped while a refresh (manual or a slow previous tick) is still
    /// running, so refreshes never overlap. Safe to call from `init`, `didSet`, or the UI — it only
    /// cancels/replaces the stored task and schedules a `@MainActor` loop.
    public func restartAutoRefreshTimer() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        guard autoRefreshEnabled else { return }
        let seconds = autoRefreshInterval.seconds
        autoRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if Task.isCancelled { return }
                guard let self else { return }
                if !self.isRefreshing {
                    await self.refreshAll()
                }
            }
        }
    }

    /// Public refresh entry point used by the launch sequence, the UI refresh buttons, and the
    /// auto-refresh timer. A reentrancy guard makes concurrent triggers safe: if a refresh — or a
    /// clear / full rebuild, which raise the same `isRefreshing` gate — is already running, the call
    /// is a no-op instead of a second pass that would interleave on the main actor and race on
    /// `sources` / `records`. This matters now that the auto-refresh timer fires `refreshAll()`
    /// periodically alongside the always-available manual triggers.
    @MainActor
    public func refreshAll(fullScan: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await performRefresh(fullScan: fullScan)
    }

    /// The actual refresh work. Assumes the caller (`refreshAll` or `rebuildAllData`) already holds
    /// the `isRefreshing` gate across the whole operation, so it never toggles the flag itself.
    /// `pruneStaleRecords` (full scans only) deletes leftovers of older parses afterwards; see
    /// `RebuildPruning` for exactly what qualifies.
    @MainActor
    private func performRefresh(fullScan: Bool = false, pruneStaleRecords: Bool = false) async {
        refreshProgress = fullScan ? L("Preparing full rescan", "准备全量重读") : L("Preparing incremental sync", "准备增量同步")
        errorMessage = nil
        // The repository is thread-safe (NSLock) and Sendable, so its heavy synchronous
        // work (writing new rows, reloading the full table) is run off the main thread via
        // detached tasks; only the UI-facing @Published mutations happen on the main actor.
        let repo = repository
        // A full scan re-reads every log from byte 0, so it starts from fresh cursors. Note where
        // each cursor stood first: a log now shorter than that was rewritten, and pruning leaves
        // records derived from it alone.
        var previousCursors: [RefreshCursorKey: Double] = [:]
        if fullScan {
            previousCursors = await Task.detached {
                let cursors = repo.allRefreshCursors()
                repo.clearRefreshCursors()
                return cursors
            }.value
        }
        let pruning = fullScan && pruneStaleRecords
        var producedKeys: [ToolKind: Set<String>] = [:]
        var fullyReadFiles: [ToolKind: [String: Int64]] = [:]
        var refreshedSources = sources
        var errors: [String] = []
        for index in refreshedSources.indices where refreshedSources[index].isEnabled {
            let source = refreshedSources[index]
            guard let adapter = registry.adapter(for: source.tool) else { continue }
            let modeText = fullScan ? L("Full read in progress", "全量读取中") : L("Incremental read in progress", "增量读取中")
            refreshedSources[index].syncStatus = SyncStatus(kind: .syncing, lastSync: Date(), message: modeText)
            sources = refreshedSources
            refreshProgress = L("Reading \(source.tool.rawValue)…", "正在\(fullScan ? "全量" : "增量")读取 \(source.tool.rawValue)…")
            do {
                let result = try await adapter.scan(source: source, pricing: pricing, cursorStore: repo, fullScan: fullScan)
                let newRecords = result.records
                await Task.detached { repo.upsert(newRecords) }.value
                if pruning {
                    producedKeys[source.tool, default: []].formUnion(newRecords.map(\.dedupeKey))
                    fullyReadFiles[source.tool, default: [:]].merge(result.fullyReadFiles) { max($0, $1) }
                }
                refreshedSources[index].syncStatus = SyncStatus(kind: .success, lastSync: Date(), message: L("Synced \(newRecords.count) new/updated", "已同步 \(newRecords.count) 条新增/更新"))
            } catch {
                errors.append("\(source.tool.rawValue): \(error.localizedDescription)")
                refreshedSources[index].syncStatus = SyncStatus(kind: .failed, lastSync: Date(), message: error.localizedDescription)
            }
        }
        sources = refreshedSources
        var reloaded = await Task.detached { repo.all() }.value
        if pruning {
            let stale = RebuildPruning.staleKeys(stored: reloaded, producedKeys: producedKeys, fullyReadFiles: fullyReadFiles, previousCursorPositions: previousCursors)
            if !stale.isEmpty {
                reloaded = await Task.detached {
                    repo.deleteRecords(dedupeKeys: stale)
                    return repo.all()
                }.value
            }
        }
        records = reloaded
        rebuildDashboardSnapshot()
        await writeWidgetSummary(records: reloaded)
        errorMessage = errors.isEmpty ? nil : errors.joined(separator: "\n")
        refreshProgress = errors.isEmpty ? L("Sync complete: \(records.count) records", "同步完成：\(records.count) 条") : L("Sync finished with \(errors.count) error(s)", "同步完成，有 \(errors.count) 个错误")
    }

    /// Entry point for the app's launch refresh. If the parser was corrected since the data was
    /// last imported, reparse everything once so historical records reflect the fix; otherwise
    /// only do the normal incremental refresh when there is nothing loaded yet.
    @MainActor
    public func refreshOnLaunch() async {
        let storedParserVersion = UserDefaults.standard.integer(forKey: Self.parserVersionDefaultsKey)
        let knownTools = Set(UserDefaults.standard.stringArray(forKey: Self.knownToolsDefaultsKey) ?? [])
        let currentTools = Set(ToolKind.allCases.map(\.rawValue))
        // Price a newly added tool's models before its first sync reads them.
        let seededTools = UserDefaults.standard.stringArray(forKey: Self.pricingSeededToolsDefaultsKey).map { Set($0) } ?? knownTools
        mergeMissingDefaultPricing(for: Self.defaultPricingForNewlySeenTools(knownTools: seededTools))
        UserDefaults.standard.set(Array(seededTools.union(currentTools)).sorted(), forKey: Self.pricingSeededToolsDefaultsKey)
        let storedCatalogVersion = UserDefaults.standard.integer(forKey: Self.pricingCatalogVersionDefaultsKey)
        if storedCatalogVersion < Self.pricingCatalogVersion {
            upgradeSupersededDefaultPricing()
            mergeMissingDefaultPricing(for: Self.pricingCatalogRows(newerThan: storedCatalogVersion).map { (tool: $0.tool, model: $0.model) })
            UserDefaults.standard.set(Self.pricingCatalogVersion, forKey: Self.pricingCatalogVersionDefaultsKey)
        }
        // Records parsed before their model had a price carry the generic fallback cost; give them
        // the real one now that a row exists (a catalog row above, or one the user added).
        var previouslyPriced = UserDefaults.standard.stringArray(forKey: Self.pricedModelsDefaultsKey).map { Set($0) }
        if !UserDefaults.standard.bool(forKey: Self.importedFallbackRepairDefaultsKey) {
            // Once: also the models still at their default prices, for records imported with a
            // fallback cost after the model was priced. An edited row never rewrites history.
            previouslyPriced = previouslyPriced?.subtracting(Self.modelsAtDefaultPrices(pricing))
        }
        if let pricedNow = await repriceFallbackPricedRecords(previouslyPricedModels: previouslyPriced) {
            UserDefaults.standard.set(pricedNow.sorted(), forKey: Self.pricedModelsDefaultsKey)
            UserDefaults.standard.set(true, forKey: Self.importedFallbackRepairDefaultsKey)
        }
        if !UserDefaults.standard.bool(forKey: Self.codexForkCopiesRemovedDefaultsKey), await removeStoredCodexForkCopies() {
            UserDefaults.standard.set(true, forKey: Self.codexForkCopiesRemovedDefaultsKey)
        }
        if storedParserVersion < Self.parserVersion {
            // A parser-version bump can newly recognize models that didn't exist before (Codex
            // gpt-5.5 / gpt-5.4 / gpt-5.4-mini, surfaced once the real model replaced the hardcoded
            // "codex"). Seed their default pricing before the reparse so cost estimates are right;
            // otherwise they fall through to the generic pricing fallback.
            mergeMissingDefaultPricing(for: Self.modelsAddedInParserV4)
            await rebuildAllData()
            // Record the version only after the seed + reparse complete, so an upgrade interrupted
            // partway re-runs cleanly next launch instead of being silently skipped.
            UserDefaults.standard.set(Self.parserVersion, forKey: Self.parserVersionDefaultsKey)
        } else if records.isEmpty {
            await refreshAll()
        } else if !currentTools.subtracting(knownTools).isEmpty {
            // A newly added tool (e.g. ZCode) has no data yet. Pick it up with a cheap incremental
            // sync rather than a full rebuild — the new tool has no cursor so it reads its own logs,
            // while existing tools resume from their cursors and read almost nothing.
            await refreshAll()
        }
        UserDefaults.standard.set(Array(currentTools), forKey: Self.knownToolsDefaultsKey)
    }

    /// `(tool, model)` pairs first recognized in parser version 4. Deliberately narrow: re-seeding
    /// the whole default set would resurrect default rows a user deleted via the deletable-pricing
    /// feature. These models only began appearing once the real Codex model replaced "codex", so
    /// they cannot have existed — let alone been deleted — in a pre-v4 database.
    public static let modelsAddedInParserV4: [(tool: ToolKind, model: String)] = [
        (.codeX, "gpt-5.5"), (.codeX, "gpt-5.4"), (.codeX, "gpt-5.4-mini")
    ]

    /// Tools whose default pricing rows are merged into an existing pricing table the first time the
    /// app sees the tool. The fresh-install seed only runs on an empty table, so without this an
    /// upgrading user's records for a new tool would be priced by the generic $3 / $15 fallback. Only
    /// tools added after this mechanism belong here: their rows cannot already be in — or have been
    /// deleted from — an older database, so the merge can't resurrect a row the user removed.
    public static let toolsSeededWhenFirstSeen: Set<ToolKind> = [.deepSeekHarness, .antigravity, .miniMaxCode, .kimiCode, .pi]

    /// The default `(tool, model)` pricing rows of `toolsSeededWhenFirstSeen` tools missing from
    /// `knownTools` (the tools a previous launch had already seen).
    public static func defaultPricingForNewlySeenTools(knownTools: Set<String>) -> [(tool: ToolKind, model: String)] {
        defaultPricing()
            .filter { toolsSeededWhenFirstSeen.contains($0.tool) && !knownTools.contains($0.tool.rawValue) }
            .map { (tool: $0.tool, model: $0.model) }
    }

    /// Records whose stored cost is the generic fallback estimate (`PricingEngine.fallbackPricing`)
    /// although `pricing` now has a row for their model, re-priced with that row. Costs are fixed when
    /// a record is parsed, so a record parsed before its model had a price keeps the $3 / $15 / $0.30
    /// fallback forever otherwise — for logs that are gone, even across a full rebuild.
    ///
    /// The cost value alone can't tell a fallback-priced record apart from one priced by a real row at
    /// the same rates (Sonnet is $3 / $15 / $0.30) or a cost its tool reported at those rates, so only
    /// `eligibleModels` are considered: the models that had no row before. `nil` considers every model
    /// — the first run, when that history isn't known yet. Pure (exposed for testing).
    public static func recordsRepricedFromFallback(_ records: [UsageRecord], pricing: [ModelPricing], eligibleModels: Set<String>? = nil) -> [UsageRecord] {
        // `PricingEngine.matchingPricing` finds a row for exactly these models (any tool's row counts).
        // Residual limit: on the first run (`eligibleModels == nil`), a cost a tool reported at exactly
        // the fallback's rates for a model that only now gets a different row would be re-priced too.
        var candidates = Set(pricing.map(\.model))
        if let eligibleModels { candidates.formIntersection(eligibleModels) }
        guard !candidates.isEmpty else { return [] }
        func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-9 * max(abs(a), abs(b)) }
        return records.compactMap { record in
            guard candidates.contains(record.model) else { return nil }
            // Detect in Double: cheap, and the stored cost went through a Double round trip anyway.
            let stored = NSDecimalNumber(decimal: record.estimatedCost).doubleValue
            let fallback = (Double(record.inputTokens) * 3 + Double(record.outputTokens) * 15 + Double(record.cacheTokens) * 0.3) / 1_000_000
            guard close(stored, fallback) else { return nil }
            let repriced = PricingEngine.estimate(record: record, pricing: pricing)
            guard !close(NSDecimalNumber(decimal: repriced).doubleValue, stored) else { return nil }
            var updated = record
            updated.estimatedCost = repriced
            return updated
        }
    }

    /// Models whose every row still has its default prices (current, or superseded by a correction):
    /// re-pricing with them can't apply a price the user set.
    public static func modelsAtDefaultPrices(_ pricing: [ModelPricing]) -> Set<String> {
        let defaults = Dictionary(grouping: defaultPricing() + supersededDefaultPricing, by: \.id)
        let edited = Set(pricing.filter { row in
            guard let bases = defaults[row.id] else { return true }
            return !bases.contains { samePrices($0, row) }
        }.map(\.model))
        return Set(pricing.map(\.model)).subtracting(edited)
    }

    /// Imported records become this Mac's own, but carry the cost their exporter estimated: one whose
    /// model the exporter had no price for (an older Windows exporter, say) has the generic fallback
    /// cost. This gives those the price this Mac has, by the rule of `recordsRepricedFromFallback`.
    public static func importedRecordsRepriced(_ records: [UsageBackup.Record], pricing: [ModelPricing]) -> [UsageBackup.Record] {
        let known = records.compactMap { r in
            ToolKind(rawValue: r.source).map { tool in
                UsageRecord(source: tool, accountId: r.accountId, apiKeyHash: r.apiKeyHash, model: r.model, timestamp: Date(timeIntervalSince1970: r.timestamp), inputTokens: r.inputTokens, outputTokens: r.outputTokens, cacheTokens: r.cacheTokens, cacheCreationTokens: r.cacheCreationTokens, estimatedCost: Decimal(r.estimatedCost), requestId: r.requestId, dedupeKey: r.dedupeKey, rawSource: r.rawSource)
            }
        }
        let costs = Dictionary(recordsRepricedFromFallback(known, pricing: pricing).map { ($0.dedupeKey, NSDecimalNumber(decimal: $0.estimatedCost).doubleValue) }) { first, _ in first }
        guard !costs.isEmpty else { return records }
        return records.map { record in
            var copy = record
            copy.estimatedCost = costs[record.dedupeKey] ?? record.estimatedCost
            return copy
        }
    }

    /// Deletes the stored copies of parent sessions' events that forked Codex sessions contributed
    /// before the parser skipped them (`CodexFork.copiedRecordKeys`), after a safety snapshot (no
    /// snapshot, no change). Only this Mac's records: a mirrored record is its device's to retract,
    /// and deleting goes through `deleteRecords`, so the retraction reaches the other Macs too.
    /// Returns false if it couldn't run (another operation holds the gate, or the snapshot failed),
    /// so the caller tries again on the next launch.
    @MainActor
    @discardableResult
    public func removeStoredCodexForkCopies() async -> Bool {
        guard !isRefreshing else { return false }
        isRefreshing = true
        defer { isRefreshing = false }
        let current = records
        let repo = repository
        guard let copies = await Task.detached(operation: { () -> [String]? in
            guard let mirrored = try? repo.mirroredKeys() else { return nil }
            return CodexFork.copiedRecordKeys(in: current).filter { !mirrored.contains($0) }
        }).value else { return false }
        guard !copies.isEmpty else { return true }
        if await writeSafetySnapshot(reason: "before-codex-fork-fix") != nil { return false }
        let reloaded = await Task.detached {
            repo.deleteRecords(dedupeKeys: copies)
            return repo.all()
        }.value
        records = reloaded
        rebuildDashboardSnapshot()
        await writeWidgetSummary(records: reloaded)
        return true
    }

    /// Applies `recordsRepricedFromFallback` to the stored records for the models that have gained a
    /// row since `previouslyPricedModels` (all models when `nil`), after a safety snapshot (no
    /// snapshot, no change). Records mirrored from another Mac keep their device's cost. A model is therefore re-priced once, when it first gets a price; editing
    /// an existing row never rewrites history. Returns the models priced now, to pass in next time —
    /// or `nil` if it couldn't run (another operation holds the gate, or the snapshot failed), so the
    /// caller keeps the old set and it runs again on the next launch.
    @MainActor
    @discardableResult
    public func repriceFallbackPricedRecords(previouslyPricedModels: Set<String>?) async -> Set<String>? {
        guard !isRefreshing else { return nil }
        isRefreshing = true
        defer { isRefreshing = false }
        let pricedNow = Set(pricing.map(\.model))
        let eligible = previouslyPricedModels.map { pricedNow.subtracting($0) }
        if eligible?.isEmpty == true { return pricedNow }
        let current = records
        let prices = pricing
        let repo = repository
        guard let repriced = await Task.detached(operation: { () -> [UsageRecord]? in
            guard let mirrored = try? repo.mirroredKeys() else { return nil }
            return Self.recordsRepricedFromFallback(current.filter { !mirrored.contains($0.dedupeKey) }, pricing: prices, eligibleModels: eligible)
        }).value else { return nil }
        guard !repriced.isEmpty else { return pricedNow }
        if await writeSafetySnapshot(reason: "before-reprice") != nil { return nil }
        let reloaded = await Task.detached {
            repo.upsert(repriced)
            return repo.all()
        }.value
        records = reloaded
        rebuildDashboardSnapshot()
        await writeWidgetSummary(records: reloaded)
        return pricedNow
    }

    /// Pure merge (exposed for testing): `existing` plus any `defaults` row matching an allowlisted
    /// `(tool, model)` that is absent from `existing`. Model names compare case-insensitively, to
    /// match the rest of the pricing system; user-edited rows are never overwritten. A default is also
    /// skipped when `existing` already prices its exact model under another tool: `PricingEngine`
    /// falls back to any tool's row for a model, and the user's own price must keep that role rather
    /// than lose it to a merged default (which sorts first after a relaunch).
    public static func pricingByAddingMissingDefaults(_ allow: [(tool: ToolKind, model: String)], to existing: [ModelPricing], from defaults: [ModelPricing]) -> [ModelPricing] {
        let key: (ToolKind, String) -> String = { "\($0.rawValue)\u{1}\($1.lowercased())" }
        let known = Set(existing.map { key($0.tool, $0.model) })
        let pricedModels = Set(existing.map(\.model))
        let allowed = Set(allow.map { key($0.tool, $0.model) })
        let missing = defaults.filter { allowed.contains(key($0.tool, $0.model)) && !known.contains(key($0.tool, $0.model)) && !pricedModels.contains($0.model) }
        return missing.isEmpty ? existing : existing + missing
    }

    /// `existing` with every row that still has a superseded default's prices set to the current default
    /// for its tool and model. Any other row, edited or not, is kept as it is.
    public static func pricingByUpgradingSupersededDefaults(_ existing: [ModelPricing]) -> [ModelPricing] {
        let current = Dictionary(defaultPricing().map { ($0.id, $0) }) { first, _ in first }
        return existing.map { row in
            guard supersededDefaultPricing.contains(where: { $0.id == row.id && samePrices($0, row) }),
                  let corrected = current[row.id] else { return row }
            return corrected
        }
    }

    static func samePrices(_ a: ModelPricing, _ b: ModelPricing) -> Bool {
        func same(_ x: Decimal, _ y: Decimal) -> Bool { abs(NSDecimalNumber(decimal: x).doubleValue - NSDecimalNumber(decimal: y).doubleValue) < 1e-9 }
        return same(a.inputPerMillion, b.inputPerMillion) && same(a.outputPerMillion, b.outputPerMillion) && same(a.cachePerMillion, b.cachePerMillion)
    }

    /// Sets the rows still at a superseded default to the corrected default (see
    /// `supersededDefaultPricing`).
    private func upgradeSupersededDefaultPricing() {
        let upgraded = Self.pricingByUpgradingSupersededDefaults(pricing)
        guard upgraded != pricing else { return }
        pricing = upgraded
        let snapshot = pricing
        let repo = repository
        writeQueue.async { repo.savePricing(snapshot) }
    }

    /// Adds default pricing rows for the allowlisted models that the persisted table is missing.
    /// The fresh-install seed in `init` only runs on an empty table, so this is how upgrading users
    /// receive pricing for models added in a later release.
    private func mergeMissingDefaultPricing(for allow: [(tool: ToolKind, model: String)]) {
        let merged = Self.pricingByAddingMissingDefaults(allow, to: pricing, from: Self.defaultPricing())
        guard merged.count != pricing.count else { return }
        pricing = merged
        let snapshot = pricing
        let repo = repository
        writeQueue.async { repo.savePricing(snapshot) }
    }

    /// Re-reads every configured log from scratch. This used to empty the table first, which
    /// permanently lost every record whose log was already gone (Claude Code keeps transcripts for
    /// 30 days). Now it upserts what it reads and prunes only provably stale leftovers — and only
    /// once a safety snapshot of the current database exists.
    @MainActor
    public func rebuildAllData() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let snapshotError = await writeSafetySnapshot(reason: "before-rebuild")
        // Call performRefresh, not refreshAll: the gate is already held here, and refreshAll's
        // reentrancy guard would otherwise turn this nested refresh into a no-op.
        await performRefresh(fullScan: true, pruneStaleRecords: snapshotError == nil)
        if let snapshotError {
            let note = L("Could not write a safety backup (\(snapshotError.localizedDescription)), so no records were pruned.", "无法写入安全备份（\(snapshotError.localizedDescription)），本次未清理任何记录。")
            errorMessage = [errorMessage, note].compactMap { $0 }.joined(separator: "\n")
        }
    }

    @MainActor
    public func clearLocalData() async {
        // Hold the busy gate across the whole clear so an auto-refresh tick can't slip in between
        // the detached clear and the `records = []` reset and re-upsert rows into the cleared DB.
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // Usage whose logs are gone can't be re-read, so never clear without a snapshot to restore
        // it from.
        if let snapshotError = await writeSafetySnapshot(reason: "before-clear") {
            errorMessage = L("Could not write a safety backup (\(snapshotError.localizedDescription)); nothing was cleared.", "无法写入安全备份（\(snapshotError.localizedDescription)），未清除任何数据。")
            return
        }
        let repo = repository
        await Task.detached { repo.clear() }.value
        records = []
        rebuildDashboardSnapshot()
    }

    // MARK: - Backup & restore

    /// Where the automatic safety snapshots are kept.
    public var safetyBackupDirectory: URL { repository.safetyBackupDirectory }

    /// Writes a full backup — every record regardless of the active filters, plus pricing and
    /// budgets — to `url`, and verifies it reads back identically. Returns the number of records.
    public func exportBackup(to url: URL) async throws -> Int {
        let repo = repository
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return try await Task.detached {
            let backup = try repo.exportBackup(exportedAt: Date(), appVersion: appVersion)
            try BackupService.write(backup, to: url)
            return backup.recordCount
        }.value
    }

    /// Reads a backup file (JSON, or a database snapshot) and works out what importing it would
    /// add. Nothing is written.
    public func prepareImport(from url: URL) async throws -> BackupImportPreview {
        let repo = repository
        return try await Task.detached {
            let backup = try BackupService.read(from: url)
            return BackupImportPreview(backup: backup, existingKeys: try repo.allDedupeKeys())
        }.value
    }

    /// Adds the backup's records that aren't stored yet (fallback-priced ones with this Mac's price, see
    /// `importedRecordsRepriced`); existing records are never changed or removed. Copies of a parent
    /// Codex session's events that a forked session's log opened with are left out (`CodexFork`). With `restoreSettings`, the backup's pricing and budgets also replace the local
    /// rows for the same tool + model / period. A safety snapshot is written first, and nothing is
    /// imported without one. Returns the number of records added.
    @MainActor
    public func applyImport(_ preview: BackupImportPreview, restoreSettings: Bool) async throws -> Int {
        guard !isRefreshing else { throw BackupError.busy }
        isRefreshing = true
        defer { isRefreshing = false }
        if let snapshotError = await writeSafetySnapshot(reason: "before-import") { throw snapshotError }
        let repo = repository
        let backup = preview.backup
        let prices = pricing
        let stored = records
        let inserted = try await Task.detached {
            // Codex fork copies (`CodexFork`) in a backup made before they were skipped stay out.
            let copies = CodexFork.copiedRecordKeys(importing: backup.records, alongside: stored)
            let incoming = backup.records.filter { !copies.contains($0.dedupeKey) }
            let inserted = try repo.importBackupRecords(Self.importedRecordsRepriced(incoming, pricing: prices))
            if restoreSettings { try repo.restoreSettings(pricing: backup.pricing, budgets: backup.budgets) }
            return inserted
        }.value
        if restoreSettings {
            pricing = repo.loadPricing()
            budgets = Self.orderedBudgets(repo.loadBudgets())
        }
        let reloaded = await Task.detached { repo.all() }.value
        records = reloaded
        rebuildDashboardSnapshot()
        await writeWidgetSummary(records: reloaded)
        return inserted
    }

    // MARK: - WebDAV sync

    /// Saves the sync account after checking that the server accepts it; the sync folder is created if
    /// needed. Nothing is saved when the check fails. The password goes to the Keychain; an empty one
    /// keeps the saved password, but only for the same server and user, so it is never sent elsewhere.
    @MainActor
    public func connectSync(server: String, username: String, password: String, folder: String) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let server = server.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            var password = password
            if password.isEmpty, server == syncSettings.server, username == syncSettings.username { password = try await savedSyncPassword() }
            let client = try WebDAVClient(server: server, folder: folder, username: username, password: password)
            _ = try await client.list()
            let newPassword = password
            try await Task.detached { try KeychainService.shared.saveAPIKey(newPassword, account: Self.syncPasswordAccount) }.value
            var settings = syncSettings
            settings.server = server
            settings.username = username
            settings.folder = folder
            syncSettings = settings
            reportSync(L("Connected. The account is saved.", "连接成功，账号已保存。"))
        } catch {
            reportSync(describeSyncError(error), failed: true)
        }
    }

    /// Forgets the sync account. Usage already merged here, and the files on the server, stay.
    @MainActor
    public func disconnectSync() {
        syncSettings = WebDAVSyncSettings()
        try? KeychainService.shared.deleteAPIKey(account: Self.syncPasswordAccount)
        syncMessage = nil
    }

    /// Reads this Mac's newest usage, then exchanges it with the other devices through the configured
    /// server. Used by the sync button and the auto-sync loop; does nothing while a sync is running.
    @MainActor
    public func syncNow() async {
        guard syncSettings.isConfigured, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        lastSyncStarted = Date()
        await refreshAll()
        do {
            let settings = syncSettings
            let client = try WebDAVClient(server: settings.server, folder: settings.folder, username: settings.username, password: try await savedSyncPassword())
            let result = try await exchangeUsage(UsageSync(folder: client, repository: repository))
            let time = Date().formatted(date: .abbreviated, time: .shortened)
            var message = L("Synced \(time): \(result.added.formatted()) records added from the server, \(result.uploaded) files uploaded.", "\(time) 同步完成：从服务器新增 \(result.added.formatted()) 条记录，上传 \(result.uploaded) 个文件。")
            if result.unreadable > 0 {
                message += L(" \(result.unreadable) files could not be read; they may come from a newer TokenScope.", "有 \(result.unreadable) 个文件无法读取，可能来自更新版本的 TokenScope。")
            }
            reportSync(message)
        } catch {
            reportSync(describeSyncError(error), failed: true)
        }
    }

    /// Read off the main thread: macOS may ask for permission first (after an update, for example).
    private func savedSyncPassword() async throws -> String {
        try await Task.detached { try KeychainService.shared.readAPIKey(account: Self.syncPasswordAccount) ?? "" }.value
    }

    /// One exchange. Only the database part holds the busy gate, so a slow server never blocks a
    /// refresh. Public for tests.
    @MainActor
    public func exchangeUsage(_ sync: UsageSync) async throws -> (added: Int, uploaded: Int, unreadable: Int) {
        let incoming = try await sync.fetch()
        while isRefreshing { try await Task.sleep(for: .milliseconds(200)) }
        isRefreshing = true
        let before = records.count
        let outgoing: UsageSync.Outgoing
        do {
            defer { isRefreshing = false }
            outgoing = try await Task.detached { try sync.merge(incoming) }.value
            if !incoming.isEmpty {
                let repo = repository
                let reloaded = await Task.detached { repo.all() }.value
                records = reloaded
                rebuildDashboardSnapshot()
                await writeWidgetSummary(records: reloaded)
                refreshProgress = L("Sync complete: \(records.count) records", "同步完成：\(records.count) 条")
            }
        }
        let added = max(0, records.count - before)
        return (added, try await sync.publish(outgoing), incoming.unreadable.count)
    }

    /// (Re)starts the auto-sync loop to match `syncSettings`, or stops it. A sync is due one interval
    /// after the latest one started (a manual sync counts) or after the loop started. The loop reads
    /// the wall clock every few minutes instead of sleeping through the whole interval: a sleep
    /// stalls while the Mac sleeps, which would stretch a 12- or 24-hour interval into days.
    private func restartAutoSyncTimer() {
        autoSyncTask?.cancel()
        autoSyncTask = nil
        guard syncSettings.isConfigured, syncSettings.automatic else { return }
        let interval = syncSettings.interval.seconds
        let loopStarted = Date()
        autoSyncTask = Task { @MainActor [weak self] in
            var anchor = loopStarted
            while !Task.isCancelled {
                if let started = self?.lastSyncStarted, started > anchor { anchor = started }
                let remaining = anchor.addingTimeInterval(interval).timeIntervalSinceNow
                if remaining > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(min(remaining, UsageStore.autoSyncCheckSeconds) * 1_000_000_000))
                    continue
                }
                anchor = Date()
                // In a task of its own: restarting this loop must not cancel a running sync.
                await Task { await self?.syncNow() }.value
            }
        }
    }

    @MainActor
    private func reportSync(_ message: String, failed: Bool = false) {
        syncMessage = message
        syncFailed = failed
    }

    private func describeSyncError(_ error: Error) -> String {
        (error as? WebDAVError)?.message(language) ?? L("Sync failed: \(error.localizedDescription)", "同步失败：\(error.localizedDescription)")
    }

    /// Writes a `SafetyBackups` snapshot ahead of an operation that deletes or rewrites stored
    /// usage, returning the error if that failed. An empty database has nothing to protect, so it
    /// is skipped — that also keeps empty snapshots from rotating out the ones that matter.
    @MainActor
    private func writeSafetySnapshot(reason: String) async -> Error? {
        guard !records.isEmpty else { return nil }
        let repo = repository
        do {
            _ = try await Task.detached { try SafetyBackups.create(of: repo, reason: reason) }.value
            return nil
        } catch {
            return error
        }
    }

    /// The widget summary walks the full record set several times, so it is computed off-main.
    @MainActor
    private func writeWidgetSummary(records: [UsageRecord]) async {
        guard let widgetSummaryURL else { return }
        let budgetsSnapshot = budgets
        let mode = budgetProgressMode
        let summary = await Task.detached { UsageStore.makeWidgetSummary(records: records, budgets: budgetsSnapshot, budgetProgressMode: mode) }.value
        try? WidgetSummaryStore.save(summary, to: widgetSummaryURL)
    }

    public func filteredRecords(now: Date = Date()) -> [UsageRecord] {
        // Precompute the active-range bounds once (cheap timestamp comparisons per record)
        // instead of calling Calendar membership for every row — this is re-run on every
        // keystroke by the details view / export, over the full record set.
        let bounds = ActiveRangeBounds(range: selectedRange, customRange: usesCustomDateRange ? customDateRange : nil, now: now, calendar: .current)
        let search = searchText
        let tool = selectedTool
        let hasSearch = !search.isEmpty
        return records.filter { record in
            guard bounds.contains(record.timestamp) else { return false }
            if let tool, tool != record.source { return false }
            if hasSearch { return Self.recordMatchesSearch(record, search) }
            return true
        }
    }

    /// Whether a record's account, model (as stored or as displayed, see `ModelName`) or API key
    /// label contains `search`.
    static func recordMatchesSearch(_ record: UsageRecord, _ search: String) -> Bool {
        record.accountId.localizedCaseInsensitiveContains(search)
            || record.model.localizedCaseInsensitiveContains(search)
            || record.apiKeyHash.localizedCaseInsensitiveContains(search)
            || ModelName.display(record.model).localizedCaseInsensitiveContains(search)
    }

    public func aggregate(range: TimeRange? = nil, now: Date = Date()) -> AggregatedUsage {
        let useCustomRange = range == nil && usesCustomDateRange
        return AggregationEngine.aggregate(records: records, range: range ?? selectedRange, customRange: useCustomRange ? customDateRange : nil, now: now)
    }

    public func trend(now: Date = Date()) -> [TrendBucket] {
        AggregationEngine.trend(records: records, range: selectedRange, customRange: usesCustomDateRange ? customDateRange : nil, now: now)
    }

    /// Synchronous rebuild used at init, after a refresh, and by tests. Bumps the generation so an
    /// in-flight off-main rebuild's (now stale) result is discarded instead of overwriting this.
    public func rebuildDashboardSnapshot(now: Date = Date()) {
        rebuildGeneration &+= 1
        dashboardSnapshot = Self.computeSnapshot(snapshotInputs(now: now))
    }

    /// Schedules a dashboard rebuild OFF the main thread, coalescing rapid filter changes so only
    /// the latest one is published. This is what every filter `didSet` calls: walking the full
    /// record set (Calendar-heavy trend bucketing, Decimal accumulation) no longer blocks the
    /// main thread, so changing the range / dates / search / tool never drops frames.
    private func scheduleDashboardRebuild() {
        rebuildGeneration &+= 1
        let generation = rebuildGeneration
        let input = snapshotInputs(now: Date())
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = UsageStore.computeSnapshot(input)
            DispatchQueue.main.async {
                guard let self, self.rebuildGeneration == generation else { return }
                self.dashboardSnapshot = snapshot
            }
        }
    }

    private func snapshotInputs(now: Date) -> SnapshotInputs {
        SnapshotInputs(
            records: records,
            selectedRange: selectedRange,
            customRange: usesCustomDateRange ? customDateRange : nil,
            searchText: searchText,
            selectedTool: selectedTool,
            budgets: budgets,
            budgetProgressMode: budgetProgressMode,
            now: now
        )
    }

    /// All inputs the dashboard snapshot depends on. Sendable, so the computation can run inside a
    /// detached task off the main actor.
    private struct SnapshotInputs: Sendable {
        let records: [UsageRecord]
        let selectedRange: TimeRange
        let customRange: CustomDateRange?
        let searchText: String
        let selectedTool: ToolKind?
        let budgets: [BudgetRule]
        let budgetProgressMode: BudgetProgressMode
        let now: Date
    }

    private struct BaseAggregates {
        var today: AggregatedUsage
        var week: AggregatedUsage
        var month: AggregatedUsage
        var all: AggregatedUsage
    }

    /// Pure dashboard computation over a Sendable input snapshot. Safe to run off the main actor.
    private static func computeSnapshot(_ input: SnapshotInputs) -> DashboardSnapshot {
        let calendar = Calendar.current
        let now = input.now
        let records = input.records
        let customRange = input.customRange

        // (1) Filter-independent aggregates (today / week / month / all) in one bounds pass.
        let base = computeBaseAggregates(records: records, now: now, calendar: calendar)

        // (2) Trend for the active range.
        let trend = AggregationEngine.trend(records: records, range: input.selectedRange, customRange: customRange, now: now, calendar: calendar)

        // (3) Filter-dependent values in a single pass using precomputed active-range bounds.
        // `records` is ordered newest-first, so the first six matches are the most recent ones.
        let bounds = ActiveRangeBounds(range: input.selectedRange, customRange: customRange, now: now, calendar: calendar)
        let search = input.searchText
        let hasSearch = !search.isEmpty
        let selectedTool = input.selectedTool
        var selected = AggregatedUsage()
        var toolGroups: [ToolKind: AggregatedUsage] = [:]
        var models = ModelBreakdownBuilder()
        var recentRecords: [UsageRecord] = []
        recentRecords.reserveCapacity(6)
        for record in records {
            guard bounds.contains(record.timestamp) else { continue }
            if let selectedTool, selectedTool != record.source { continue }
            if hasSearch, !recordMatchesSearch(record, search) { continue }
            accumulate(&selected, record)
            var group = toolGroups[record.source] ?? AggregatedUsage()
            accumulate(&group, record)
            toolGroups[record.source] = group
            models.add(record)
            if recentRecords.count < 6 { recentRecords.append(record) }
        }

        let usageByBudgetPeriod: [BudgetPeriod: AggregatedUsage] = [
            .daily: base.today,
            .weekly: base.week,
            .monthly: base.month
        ]
        let budgetRows = input.budgets.map { rule in
            BudgetProgressSnapshot(rule: rule, usage: usageByBudgetPeriod[rule.period] ?? AggregatedUsage(), mode: input.budgetProgressMode)
        }
        return DashboardSnapshot(today: base.today, week: base.week, month: base.month, selected: selected, all: base.all, trend: trend, toolGroups: toolGroups, recentRecords: recentRecords, budgetRows: budgetRows, modelGroups: models.build())
    }

    /// Computes today/week/month/all in a single pass using precomputed half-open bounds (cheap
    /// `Date` comparisons), matching `TimeRange.contains` exactly.
    private static func computeBaseAggregates(records: [UsageRecord], now: Date, calendar: Calendar) -> BaseAggregates {
        let todayBounds = ActiveRangeBounds(range: .today, customRange: nil, now: now, calendar: calendar)
        let weekBounds = ActiveRangeBounds(range: .week, customRange: nil, now: now, calendar: calendar)
        let monthBounds = ActiveRangeBounds(range: .month, customRange: nil, now: now, calendar: calendar)
        var today = AggregatedUsage()
        var week = AggregatedUsage()
        var month = AggregatedUsage()
        var all = AggregatedUsage()
        for record in records {
            let timestamp = record.timestamp
            accumulate(&all, record)
            if todayBounds.contains(timestamp) { accumulate(&today, record) }
            if weekBounds.contains(timestamp) { accumulate(&week, record) }
            if monthBounds.contains(timestamp) { accumulate(&month, record) }
        }
        return BaseAggregates(today: today, week: week, month: month, all: all)
    }

    private static func accumulate(_ aggregate: inout AggregatedUsage, _ record: UsageRecord) {
        aggregate.add(record)
    }

    public func activeRangeContains(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        if usesCustomDateRange {
            return customDateRange.contains(date, calendar: calendar)
        }
        return selectedRange.contains(date, calendar: calendar, now: now)
    }

    public func widgetSummary(now: Date = Date()) -> WidgetSummary {
        Self.makeWidgetSummary(records: records, budgets: budgets, budgetProgressMode: budgetProgressMode, now: now)
    }

    /// Pure, off-actor-callable widget-summary computation. Takes only Sendable inputs so it
    /// can run inside a detached task (it walks the full record set several times).
    public static func makeWidgetSummary(records: [UsageRecord], budgets: [BudgetRule], budgetProgressMode: BudgetProgressMode, now: Date = Date()) -> WidgetSummary {
        let today = AggregationEngine.aggregate(records: records, range: .today, now: now)
        let week = AggregationEngine.aggregate(records: records, range: .week, now: now)
        let month = AggregationEngine.aggregate(records: records, range: .month, now: now)
        let dailyBudget = budgets.first { $0.period == .daily } ?? BudgetRule(period: .daily, tokenLimit: 1, costLimit: 1)
        let toolTotals = AggregationEngine.groupByTool(records: records, range: .today, now: now).mapKeys { $0.rawValue }.mapValues { $0.totalTokens }
        let modelTotals = AggregationEngine.groupByModel(records: records, range: .today, now: now).mapValues { $0.totalTokens }
        return WidgetSummary(generatedAt: now, todayTokens: today.totalTokens, weekTokens: week.totalTokens, monthTokens: month.totalTokens, todayCost: today.estimatedCost, weekCost: week.estimatedCost, monthCost: month.estimatedCost, budgetProgress: BudgetEngine.progress(usage: today, rule: dailyBudget, mode: budgetProgressMode), toolTotals: toolTotals, modelTotals: modelTotals, trend: AggregationEngine.trend(records: records, range: .today, now: now))
    }

    public func setPricing(_ item: ModelPricing) {
        if let index = pricing.firstIndex(where: { $0.tool == item.tool && $0.model.caseInsensitiveCompare(item.model) == .orderedSame }) {
            pricing[index] = item
        } else {
            pricing.append(item)
        }
        let repo = repository
        writeQueue.async { repo.upsertPricing(item) }
    }

    public func deletePricing(_ item: ModelPricing) {
        pricing.removeAll { $0.id == item.id }
        let repo = repository
        writeQueue.async { repo.deletePricing(item) }
    }

    public func saveAllPricing() {
        let repo = repository
        let snapshot = pricing
        writeQueue.async { repo.savePricing(snapshot) }
    }

    public func setBudget(_ item: BudgetRule) {
        if let index = budgets.firstIndex(where: { $0.period == item.period }) {
            budgets[index] = item
        } else {
            budgets.append(item)
            budgets = Self.orderedBudgets(budgets)
        }
        let repo = repository
        writeQueue.async { repo.upsertBudget(item) }
    }

    public func saveAllBudgets() {
        budgets = Self.orderedBudgets(budgets)
        let repo = repository
        let snapshot = budgets
        writeQueue.async { repo.saveBudgets(snapshot) }
    }

    public static func defaultSources() -> [UsageSource] {
        ToolKind.allCases.map { tool in
            UsageSource(tool: tool, name: "\(tool.rawValue) auto-discovery", accountId: "auto-\(tool.rawValue.lowercased())", apiKeyIdentity: "auto-discovered", localLogPath: "")
        }
    }

    public static func defaultBudgets() -> [BudgetRule] {
        [
            BudgetRule(period: .daily, tokenLimit: 100_000, costLimit: 10),
            BudgetRule(period: .weekly, tokenLimit: 500_000, costLimit: 50),
            BudgetRule(period: .monthly, tokenLimit: 2_000_000, costLimit: 200)
        ]
    }

    public static func orderedBudgets(_ budgets: [BudgetRule]) -> [BudgetRule] {
        BudgetPeriod.allCases.compactMap { period in budgets.first { $0.period == period } }
    }

    public static func defaultPricing() -> [ModelPricing] {
        basePricing + pricingCatalog
    }

    /// Current models at their official list prices when added (version 1 on 2026-11-11), USD per million
    /// tokens (input, output, cache read), short-context / standard tier. Upgrading users receive the
    /// rows their table lacks once per catalog version (`pricingCatalogVersion`). One cache price covers
    /// cache reads and writes; it is the read price, as reads dominate.
    public static let pricingCatalog: [ModelPricing] = pricingCatalogByVersion.flatMap(\.rows)

    /// `pricingCatalog` by the catalog version that added each row. A bump merges only the rows newer
    /// than the version the table last received, so a catalog row the user deleted stays deleted.
    static let pricingCatalogByVersion: [(version: Int, rows: [ModelPricing])] = [
        (1, pricingCatalogV1),
        (2, pricingCatalogV2),
        (3, pricingCatalogV3),
    ]

    /// The catalog rows added after `version` (every row for 0, a table that never received one).
    public static func pricingCatalogRows(newerThan version: Int) -> [ModelPricing] {
        pricingCatalogByVersion.filter { $0.version > version }.flatMap(\.rows)
    }

    private static let pricingCatalogV1: [ModelPricing] = [
        // Anthropic (platform.claude.com pricing).
        ModelPricing(tool: .claudeCode, model: "claude-fable-5-2", inputPerMillion: 8, outputPerMillion: 40, cachePerMillion: 0.2),
        ModelPricing(tool: .claudeCode, model: "claude-fable-5-1", inputPerMillion: 10, outputPerMillion: 50, cachePerMillion: 0.25),
        ModelPricing(tool: .claudeCode, model: "claude-fable-5", inputPerMillion: 10, outputPerMillion: 50, cachePerMillion: 1),
        ModelPricing(tool: .claudeCode, model: "claude-opus-5-5", inputPerMillion: 4, outputPerMillion: 20, cachePerMillion: 0.2),
        ModelPricing(tool: .claudeCode, model: "claude-opus-5", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4-8", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4-7", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4-6", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        ModelPricing(tool: .claudeCode, model: "claude-sonnet-5-5", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.1),
        ModelPricing(tool: .claudeCode, model: "claude-sonnet-5", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.2),
        ModelPricing(tool: .claudeCode, model: "claude-sonnet-4-6", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .claudeCode, model: "claude-haiku-5-5", inputPerMillion: 0.1, outputPerMillion: 0.5, cachePerMillion: 0.01),
        ModelPricing(tool: .claudeCode, model: "claude-haiku-4-5", inputPerMillion: 1, outputPerMillion: 5, cachePerMillion: 0.1),
        ModelPricing(tool: .claudeCode, model: "claude-haiku-4-5-20251001", inputPerMillion: 1, outputPerMillion: 5, cachePerMillion: 0.1),
        ModelPricing(tool: .hermes, model: "anthropic/claude-opus-4.7", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        // OpenAI (developers.openai.com/api/docs/pricing). codex-auto-review is Codex's approval
        // reviewer, priced as gpt-5.6-luna (what Codex uses for it with an API key). gpt-image-2's
        // output tokens are image tokens.
        ModelPricing(tool: .codeX, model: "gpt-5.6-sol", inputPerMillion: 5, outputPerMillion: 30, cachePerMillion: 0.5),
        ModelPricing(tool: .codeX, model: "gpt-5.6-terra", inputPerMillion: 2, outputPerMillion: 12, cachePerMillion: 0.2),
        ModelPricing(tool: .codeX, model: "gpt-6-astra", inputPerMillion: 10, outputPerMillion: 50, cachePerMillion: 1),
        ModelPricing(tool: .codeX, model: "gpt-6.1-sol", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.1),
        ModelPricing(tool: .codeX, model: "codex-auto-review", inputPerMillion: 0.2, outputPerMillion: 1.2, cachePerMillion: 0.02),
        ModelPricing(tool: .hermes, model: "gpt-image-2", inputPerMillion: 5, outputPerMillion: 30, cachePerMillion: 1.25),
        // Zhipu (docs.z.ai pricing). glm-5-turbo has left the live page; its last listed price.
        ModelPricing(tool: .openCode, model: "glm-5.3", inputPerMillion: 1.4, outputPerMillion: 4.4, cachePerMillion: 0.26),
        ModelPricing(tool: .hermes, model: "glm-5.1", inputPerMillion: 1.4, outputPerMillion: 4.4, cachePerMillion: 0.26),
        ModelPricing(tool: .hermes, model: "glm-5-turbo", inputPerMillion: 1.2, outputPerMillion: 4, cachePerMillion: 0.24),
        // DeepSeek (api-docs.deepseek.com pricing): peak rates; off-peak hours are half price.
        // deepseek-v4.1-flash-abliterated is a gateway's variant of deepseek-flash.
        ModelPricing(tool: .openCode, model: "deepseek-v4.1-flash-abliterated", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.006),
        ModelPricing(tool: .qoder, model: "DeepSeek-V4-Pro", inputPerMillion: 1.32, outputPerMillion: 3.96, cachePerMillion: 0.044),
        // Xiaomi MiMo (mimo.mi.com) and Moonshot Kimi (platform.kimi.ai).
        ModelPricing(tool: .hermes, model: "mimo-v2.5-pro", inputPerMillion: 0.435, outputPerMillion: 0.87, cachePerMillion: 0.0036),
        ModelPricing(tool: .hermes, model: "moonshotai/kimi-k2.6", inputPerMillion: 0.95, outputPerMillion: 4, cachePerMillion: 0.16),
    ]

    private static let pricingCatalogV2: [ModelPricing] = [
        // Catalog version 2 (2026-12-04): GPT-6.2, standard short-context prices.
        ModelPricing(tool: .codeX, model: "gpt-6.2-astra", inputPerMillion: 8, outputPerMillion: 40, cachePerMillion: 0.4),
        ModelPricing(tool: .codeX, model: "gpt-6.2-sol", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.1),
    ]

    private static let pricingCatalogV3: [ModelPricing] = [
        // Catalog version 3 (2026-12-15): models released since, and models tools log that had no row,
        // each checked on the provider's own price page: standard tier, shortest context tier, peak
        // hours, cache = cache-hit read price.
        // OpenAI: GPT-6.3 Astra (2026-12-11; same price as GPT-6.2 Astra), and the GPT-6 models Codex
        // offers. gpt-6-cyber is Trusted Access only.
        ModelPricing(tool: .codeX, model: "gpt-6.3-astra", inputPerMillion: 8, outputPerMillion: 40, cachePerMillion: 0.4),
        ModelPricing(tool: .codeX, model: "gpt-6.1-terra", inputPerMillion: 1, outputPerMillion: 5, cachePerMillion: 0.05),
        ModelPricing(tool: .codeX, model: "gpt-6-sol", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.2),
        ModelPricing(tool: .codeX, model: "gpt-6-luna", inputPerMillion: 0.1, outputPerMillion: 0.5, cachePerMillion: 0.01),
        ModelPricing(tool: .codeX, model: "gpt-6-cyber", inputPerMillion: 20, outputPerMillion: 100, cachePerMillion: 2),
        // Anthropic: Claude Mythos (verified organizations only; 5.2 launched with Fable 5.2), Opus 4.5
        // (retiring 2027-01-22) and the dated ids older Claude Code versions logged for Opus 4.1 and 4.
        ModelPricing(tool: .claudeCode, model: "claude-mythos-5-2", inputPerMillion: 8, outputPerMillion: 40, cachePerMillion: 0.2),
        ModelPricing(tool: .claudeCode, model: "claude-mythos-5-1", inputPerMillion: 10, outputPerMillion: 50, cachePerMillion: 0.25),
        ModelPricing(tool: .claudeCode, model: "claude-mythos-5", inputPerMillion: 10, outputPerMillion: 50, cachePerMillion: 1),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4-5", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4-5-20251101", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4-1-20250805", inputPerMillion: 15, outputPerMillion: 75, cachePerMillion: 1.5),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4-20250514", inputPerMillion: 15, outputPerMillion: 75, cachePerMillion: 1.5),
        // Alibaba Qwen (Model Studio, international deployment): one input tier up to 1M tokens; the
        // cache price is the implicit cache hit, which these models price below the usual 20%.
        // qwen4-35b-a3b-balanced is a local quantized build of the open Qwen4-35B-A3B, priced as it.
        ModelPricing(tool: .openCode, model: "qwen4-max", inputPerMillion: 1.5, outputPerMillion: 4.5, cachePerMillion: 0.075),
        ModelPricing(tool: .openCode, model: "qwen4-35b-a3b", inputPerMillion: 0.06, outputPerMillion: 0.36, cachePerMillion: 0.003),
        ModelPricing(tool: .openCode, model: "qwen4-35b-a3b-balanced", inputPerMillion: 0.06, outputPerMillion: 0.36, cachePerMillion: 0.003),
        ModelPricing(tool: .openCode, model: "qwen3.8-max", inputPerMillion: 2, outputPerMillion: 6, cachePerMillion: 0.25),
        ModelPricing(tool: .openCode, model: "qwen3.8-flash", inputPerMillion: 0.15, outputPerMillion: 0.47, cachePerMillion: 0.016),
        // Zhipu (docs.z.ai): GLM-5.4 (2026-12-02; same price as GLM-5.3) and the GLM-5.3 Flash tiers.
        ModelPricing(tool: .openCode, model: "glm-5.4", inputPerMillion: 1.4, outputPerMillion: 4.4, cachePerMillion: 0.26),
        ModelPricing(tool: .openCode, model: "glm-5.3-flash", inputPerMillion: 0.15, outputPerMillion: 0.5, cachePerMillion: 0.03),
        ModelPricing(tool: .openCode, model: "glm-5.3-flashx", inputPerMillion: 0.37, outputPerMillion: 1.25, cachePerMillion: 0.075),
        // DeepSeek: the dated snapshot ids Alibaba Model Studio and gateways serve deepseek-flash under
        // (…-1017 until 2026-12-14, then …-1214) and deepseek-v4-pro under (…-0813), at DeepSeek's own
        // peak prices.
        ModelPricing(tool: .openCode, model: "deepseek-v4.1-flash-1214", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.006),
        ModelPricing(tool: .openCode, model: "deepseek-v4.1-flash-1017", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.006),
        ModelPricing(tool: .openCode, model: "deepseek-v4-pro-0813", inputPerMillion: 1.32, outputPerMillion: 3.96, cachePerMillion: 0.044),
        // A reseller gateway's name for Kimi K3.1 Pro, priced as it.
        ModelPricing(tool: .openCode, model: "kimi-k3.1-pro-ad", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.2),
        // MiniMax (platform.minimax.io): M4 Highspeed (pay-as-you-go only, twice M4), and DeepSeek Flash
        // as MiniMax Code offers it.
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M4-Highspeed", inputPerMillion: 1.6, outputPerMillion: 6.2, cachePerMillion: 0.1),
        ModelPricing(tool: .miniMaxCode, model: "DeepSeek-Flash", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.006),
        // Xiaomi MiMo V2.6, which replaced V2.5 (overseas USD prices).
        ModelPricing(tool: .hermes, model: "mimo-v2.6-pro", inputPerMillion: 0.435, outputPerMillion: 0.87, cachePerMillion: 0.0036),
        ModelPricing(tool: .hermes, model: "mimo-v2.6-flash", inputPerMillion: 0.14, outputPerMillion: 0.28, cachePerMillion: 0.0028),
        ModelPricing(tool: .hermes, model: "mimo-v2.6-pro-ultraspeed", inputPerMillion: 4.35, outputPerMillion: 8.7, cachePerMillion: 0.036),
        // Google: the earlier Gemini Flash models Antigravity Enterprise still offers (3.7 is billed as
        // 3.8), at the standard price; an introductory price halves it until 2026-12-31.
        ModelPricing(tool: .antigravity, model: "gemini-3.6-flash", inputPerMillion: 1.5, outputPerMillion: 7.5, cachePerMillion: 0.15),
        ModelPricing(tool: .antigravity, model: "gemini-3.7-flash", inputPerMillion: 1.5, outputPerMillion: 7.5, cachePerMillion: 0.15),
    ]

    /// Default rows whose values were corrected since, at the values earlier versions seeded. A row still
    /// at one of them was never edited by the user, so the next catalog version replaces it with the
    /// corrected default (`pricingByUpgradingSupersededDefaults`), and `modelsAtDefaultPrices` counts it
    /// as a default. Record costs stay as they were read. Mirrored by `supersededDefaultPrices` in
    /// tools/windows-exporter/desktop_pricing.go.
    static let supersededDefaultPricing: [ModelPricing] = [
        ModelPricing(tool: .codeX, model: "gpt-5.5", inputPerMillion: 5, outputPerMillion: 20, cachePerMillion: 0.5),
        ModelPricing(tool: .codeX, model: "gpt-5.4", inputPerMillion: 5, outputPerMillion: 20, cachePerMillion: 0.5),
        ModelPricing(tool: .codeX, model: "gpt-5.4-mini", inputPerMillion: 0.5, outputPerMillion: 2, cachePerMillion: 0.1),
        ModelPricing(tool: .hermes, model: "gpt-5.5", inputPerMillion: 5, outputPerMillion: 20, cachePerMillion: 0.5),
        ModelPricing(tool: .zCode, model: "GLM-5.2", inputPerMillion: 0.6, outputPerMillion: 2.2, cachePerMillion: 0.11),
        ModelPricing(tool: .zCode, model: "GLM-5", inputPerMillion: 0.6, outputPerMillion: 2.2, cachePerMillion: 0.11),
    ]

    private static let basePricing: [ModelPricing] = [
        ModelPricing(tool: .claudeCode, model: "claude-sonnet-4.5", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .claudeCode, model: "claude-opus-4.1", inputPerMillion: 15, outputPerMillion: 75, cachePerMillion: 1.5),
        // gpt-5.5, gpt-5.4 and gpt-5.4-mini at their list prices since catalog version 3 (earlier seeds
        // had 5 / 20 / 0.5 and 0.5 / 2 / 0.1: `supersededDefaultPricing`).
        ModelPricing(tool: .codeX, model: "gpt-5.5", inputPerMillion: 5, outputPerMillion: 30, cachePerMillion: 0.5),
        ModelPricing(tool: .codeX, model: "gpt-5.4", inputPerMillion: 2.5, outputPerMillion: 15, cachePerMillion: 0.25),
        ModelPricing(tool: .codeX, model: "gpt-5.4-mini", inputPerMillion: 0.75, outputPerMillion: 4.5, cachePerMillion: 0.075),
        ModelPricing(tool: .codeX, model: "gpt-5.1-codex", inputPerMillion: 5, outputPerMillion: 20, cachePerMillion: 0.5),
        ModelPricing(tool: .codeX, model: "gpt-5-mini", inputPerMillion: 0.5, outputPerMillion: 2, cachePerMillion: 0.1),
        ModelPricing(tool: .hermes, model: "gpt-5.5", inputPerMillion: 5, outputPerMillion: 30, cachePerMillion: 0.5),
        ModelPricing(tool: .hermes, model: "claude-sonnet-4", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .openClaw, model: "openclaw-agent", inputPerMillion: 1, outputPerMillion: 3, cachePerMillion: 0.1),
        ModelPricing(tool: .openClaw, model: "qwen3-coder", inputPerMillion: 0.8, outputPerMillion: 2.4, cachePerMillion: 0.08),
        ModelPricing(tool: .openCode, model: "opencode", inputPerMillion: 1, outputPerMillion: 3, cachePerMillion: 0.1),
        ModelPricing(tool: .openCode, model: "claude-sonnet-4", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .openCode, model: "gpt-5.1-codex", inputPerMillion: 5, outputPerMillion: 20, cachePerMillion: 0.5),
        ModelPricing(tool: .qoder, model: "qoder", inputPerMillion: 1, outputPerMillion: 3, cachePerMillion: 0.1),
        ModelPricing(tool: .qoder, model: "qmodel_latest", inputPerMillion: 1, outputPerMillion: 3, cachePerMillion: 0.1),
        ModelPricing(tool: .qoder, model: "claude-sonnet-4", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        // Z.ai list prices since catalog version 3 (earlier seeds had GLM-4.7's 0.6 / 2.2 / 0.11:
        // `supersededDefaultPricing`).
        ModelPricing(tool: .zCode, model: "GLM-5.2", inputPerMillion: 1.4, outputPerMillion: 4.4, cachePerMillion: 0.26),
        ModelPricing(tool: .zCode, model: "GLM-5", inputPerMillion: 1, outputPerMillion: 3.2, cachePerMillion: 0.2),
        // DeepSeek Harness: DeepSeek's official peak prices, USD per 1M (cache-miss input / output /
        // cache-hit input); off-peak hours are half price. deepseek-v4.1-flash is deepseek-flash under
        // the name OpenAI-compatible gateways use; deepseek-v4-flash (DSH's ACP default) is a retired
        // name now served and billed as deepseek-flash. gpt-6.1-sol and glm-5.3 are the providers'
        // own list prices, for DSH routes through third-party gateways.
        ModelPricing(tool: .deepSeekHarness, model: "deepseek-flash", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.006),
        ModelPricing(tool: .deepSeekHarness, model: "deepseek-v4.1-flash", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.006),
        ModelPricing(tool: .deepSeekHarness, model: "deepseek-v4-pro", inputPerMillion: 1.32, outputPerMillion: 3.96, cachePerMillion: 0.044),
        ModelPricing(tool: .deepSeekHarness, model: "deepseek-v4-flash", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.006),
        ModelPricing(tool: .deepSeekHarness, model: "gpt-6.1-sol", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.1),
        ModelPricing(tool: .deepSeekHarness, model: "glm-5.3", inputPerMillion: 1.4, outputPerMillion: 4.4, cachePerMillion: 0.26),
        // Antigravity: Google's Gemini API list prices (aistudio.google.com/docs/pricing, 2026-11-29),
        // USD per 1M, standard tier (input / output incl. thinking / cached input). gemini-3.8-flash is
        // at its standard price; an introductory 0.75 / 3.75 / 0.075 applies until 2026-12-31. Argon
        // is retired and billed as Carbon (same price). The Claude rows are Anthropic's list prices
        // for the models Antigravity offers.
        ModelPricing(tool: .antigravity, model: "gemini-4-neon", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.15),
        ModelPricing(tool: .antigravity, model: "gemini-4-carbon", inputPerMillion: 4, outputPerMillion: 20, cachePerMillion: 0.2),
        ModelPricing(tool: .antigravity, model: "gemini-4-argon", inputPerMillion: 4, outputPerMillion: 20, cachePerMillion: 0.2),
        ModelPricing(tool: .antigravity, model: "gemini-4-hydrogen", inputPerMillion: 1.5, outputPerMillion: 7.5, cachePerMillion: 0.075),
        ModelPricing(tool: .antigravity, model: "gemini-3.8-flash", inputPerMillion: 1.5, outputPerMillion: 7.5, cachePerMillion: 0.15),
        ModelPricing(tool: .antigravity, model: "claude-opus-5-5", inputPerMillion: 4, outputPerMillion: 20, cachePerMillion: 0.2),
        ModelPricing(tool: .antigravity, model: "claude-sonnet-5-5", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.1),
        // MiniMax Code: MiniMax's pay-as-you-go list prices (platform.minimax.io, 2026-12-08), USD per
        // 1M (input / output / cache read). On a Token Plan the runtime reports no cost, so these
        // estimate it. MiniMax-M3.1-Flash-Preview is a Token Plan model priced as MiniMax-M3.1-Flash.
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M4", inputPerMillion: 0.8, outputPerMillion: 3.1, cachePerMillion: 0.05),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M3.1-Flash", inputPerMillion: 0.15, outputPerMillion: 0.6, cachePerMillion: 0.015),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M3.1-Flash-Preview", inputPerMillion: 0.15, outputPerMillion: 0.6, cachePerMillion: 0.015),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M3", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.06),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M2.7", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.06),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M2.7-highspeed", inputPerMillion: 0.6, outputPerMillion: 2.4, cachePerMillion: 0.06),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M2.5", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.03),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M2.5-highspeed", inputPerMillion: 0.6, outputPerMillion: 2.4, cachePerMillion: 0.03),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M2.1", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.03),
        ModelPricing(tool: .miniMaxCode, model: "MiniMax-M2", inputPerMillion: 0.3, outputPerMillion: 1.2, cachePerMillion: 0.03),
        // Kimi Code: Moonshot's API list prices (platform.kimi.ai, 2026-12-08), USD per 1M. The
        // subscription's own model ids — the CLI's `kimi-code/<id>` (k3, kimi-for-coding, …) and the
        // desktop agent's (k3-agent, k3d1-agent = K3.1, k2d8-preview = K2.8) — are priced as the API
        // model each corresponds to; kimi-for-coding and K2.8 preview as kimi-k2.7-code.
        ModelPricing(tool: .kimiCode, model: "kimi-k3.1-pro", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.2),
        ModelPricing(tool: .kimiCode, model: "kimi-k3.1-pro-highspeed", inputPerMillion: 4, outputPerMillion: 20, cachePerMillion: 0.2),
        ModelPricing(tool: .kimiCode, model: "kimi-k3", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .kimiCode, model: "kimi-k2.7-code", inputPerMillion: 0.95, outputPerMillion: 4, cachePerMillion: 0.19),
        ModelPricing(tool: .kimiCode, model: "kimi-k2.7-code-highspeed", inputPerMillion: 1.9, outputPerMillion: 8, cachePerMillion: 0.38),
        ModelPricing(tool: .kimiCode, model: "kimi-k2.6", inputPerMillion: 0.95, outputPerMillion: 4, cachePerMillion: 0.16),
        ModelPricing(tool: .kimiCode, model: "k3.1-pro", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.2),
        ModelPricing(tool: .kimiCode, model: "k3.1-pro-highspeed", inputPerMillion: 4, outputPerMillion: 20, cachePerMillion: 0.2),
        ModelPricing(tool: .kimiCode, model: "k3", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .kimiCode, model: "k3-256k", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .kimiCode, model: "kimi-for-coding", inputPerMillion: 0.95, outputPerMillion: 4, cachePerMillion: 0.19),
        ModelPricing(tool: .kimiCode, model: "kimi-for-coding-highspeed", inputPerMillion: 1.9, outputPerMillion: 8, cachePerMillion: 0.38),
        ModelPricing(tool: .kimiCode, model: "k3-agent", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .kimiCode, model: "k3d1-agent", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.2),
        ModelPricing(tool: .kimiCode, model: "k2d8-preview", inputPerMillion: 0.95, outputPerMillion: 4, cachePerMillion: 0.19),
        // Pi: records carry Pi's own cost (its model catalog), so these only price a request Pi
        // reports at 0. Its main models that other tools log are priced by their rows; these add
        // GitHub Copilot's dotted Claude ids at Anthropic's prices for the same models, GLM-5.2 under
        // Pi's lower-case id at Z.ai's price for it, and list prices for models no other tool logs:
        // xAI's for Grok (under 200k-token prompts) and OpenAI's for gpt-5.6-luna (checked 2026-12-17).
        // Pi's catalog has many more models; one without a row is estimated at the fallback.
        ModelPricing(tool: .pi, model: "claude-opus-5.5", inputPerMillion: 4, outputPerMillion: 20, cachePerMillion: 0.2),
        ModelPricing(tool: .pi, model: "claude-sonnet-5.5", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.1),
        ModelPricing(tool: .pi, model: "claude-haiku-5.5", inputPerMillion: 0.1, outputPerMillion: 0.5, cachePerMillion: 0.01),
        ModelPricing(tool: .pi, model: "claude-fable-5.2", inputPerMillion: 8, outputPerMillion: 40, cachePerMillion: 0.2),
        ModelPricing(tool: .pi, model: "claude-fable-5.1", inputPerMillion: 10, outputPerMillion: 50, cachePerMillion: 0.25),
        ModelPricing(tool: .pi, model: "claude-opus-4.8", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5),
        ModelPricing(tool: .pi, model: "claude-sonnet-4.6", inputPerMillion: 3, outputPerMillion: 15, cachePerMillion: 0.3),
        ModelPricing(tool: .pi, model: "claude-haiku-4.5", inputPerMillion: 1, outputPerMillion: 5, cachePerMillion: 0.1),
        ModelPricing(tool: .pi, model: "glm-5.2", inputPerMillion: 1.4, outputPerMillion: 4.4, cachePerMillion: 0.26),
        ModelPricing(tool: .pi, model: "grok-4.7", inputPerMillion: 2, outputPerMillion: 6, cachePerMillion: 0.5),
        ModelPricing(tool: .pi, model: "grok-4.6", inputPerMillion: 2, outputPerMillion: 6, cachePerMillion: 0.5),
        ModelPricing(tool: .pi, model: "gpt-5.6-luna", inputPerMillion: 0.2, outputPerMillion: 1.2, cachePerMillion: 0.02)
    ]
}

private extension Dictionary {
    func mapKeys<T: Hashable>(_ transform: (Key) -> T) -> [T: Value] {
        Dictionary<T, Value>(uniqueKeysWithValues: map { (transform($0.key), $0.value) })
    }
}

/// Precomputed time bounds for the active range, so membership is a couple of cheap
/// `Date` comparisons per record instead of a `Calendar` granularity call per record.
/// The bounds are derived to match `TimeRange.contains` / `CustomDateRange.contains`
/// exactly: today/week/month are half-open `[start, end)` intervals (equivalent to
/// `Calendar.isDate(_:equalTo:toGranularity:)`), and the custom range is the closed
/// `[startOfDay(start), 23:59:59(end)]` interval `CustomDateRange.contains` uses.
private struct ActiveRangeBounds {
    private enum Kind {
        case all
        case halfOpen(Date, Date)
        case closed(Date, Date)
    }
    private let kind: Kind

    init(range: TimeRange, customRange: CustomDateRange?, now: Date, calendar: Calendar) {
        if let customRange {
            let start = calendar.startOfDay(for: customRange.start)
            let end = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: customRange.end) ?? customRange.end
            kind = .closed(start, end)
            return
        }
        switch range {
        case .all:
            kind = .all
        case .today:
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
            kind = .halfOpen(start, end)
        case .week:
            if let interval = calendar.dateInterval(of: .weekOfYear, for: now) {
                kind = .halfOpen(interval.start, interval.end)
            } else {
                kind = .all
            }
        case .month:
            if let interval = calendar.dateInterval(of: .month, for: now) {
                kind = .halfOpen(interval.start, interval.end)
            } else {
                kind = .all
            }
        }
    }

    func contains(_ date: Date) -> Bool {
        switch kind {
        case .all:
            return true
        case .halfOpen(let start, let end):
            return date >= start && date < end
        case .closed(let start, let end):
            return date >= start && date <= end
        }
    }
}
