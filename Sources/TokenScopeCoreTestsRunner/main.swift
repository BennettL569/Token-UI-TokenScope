import Foundation
import SQLite3
import TokenScopeCore

@main
struct TokenScopeCoreTestsRunner {
    static func main() async throws {
        // Single source of truth for the check list — the printed count is derived from it, so it
        // can never drift, and a failure reports which check broke.
        let checks: [(name: String, run: () async throws -> Void)] = [
            ("pricingEngineCalculatesInputOutputAndCacheCost", { try pricingEngineCalculatesInputOutputAndCacheCost() }),
            ("dedupeUsesRequestIdWhenAvailable", { try dedupeUsesRequestIdWhenAvailable() }),
            ("dedupeFallbackIsStableForSamePayload", { try dedupeFallbackIsStableForSamePayload() }),
            ("maskingDoesNotExposeFullAPIKey", { try maskingDoesNotExposeFullAPIKey() }),
            ("aggregationFiltersToday", { try aggregationFiltersToday() }),
            ("aggregationFiltersCustomDateRange", { try aggregationFiltersCustomDateRange() }),
            ("aggregationCustomRangeIncludesEndDayButNotNextDay", { try aggregationCustomRangeIncludesEndDayButNotNextDay() }),
            ("aggregationTracksRequestCountAndCacheCreation", { try aggregationTracksRequestCountAndCacheCreation() }),
            ("budgetAlertLevels", { try budgetAlertLevels() }),
            ("exportRedactsIdentifiersByDefault", { try exportRedactsIdentifiersByDefault() }),
            ("exportRedactsRawSourceWhenIdentifiersExcluded", { try exportRedactsRawSourceWhenIdentifiersExcluded() }),
            ("repositoryDeduplicatesRecords", { try await repositoryDeduplicatesRecords() }),
            ("claudeParserReadsUsageLine", { try claudeParserReadsUsageLine() }),
            ("claudeParserDoesNotDoubleCountCacheCreation", { try claudeParserDoesNotDoubleCountCacheCreation() }),
            ("codexParserReadsTokenCountLine", { try codexParserReadsTokenCountLine() }),
            ("codexParserSkipsCumulativeOnlyTokenCount", { try codexParserSkipsCumulativeOnlyTokenCount() }),
            ("codexParserExtractsModelFromTurnContext", { try codexParserExtractsModelFromTurnContext() }),
            ("codexAdapterThreadsModelAndSurvivesIncrementalResume", { try await codexAdapterThreadsModelAndSurvivesIncrementalResume() }),
            ("pricingMergeSeedsNewModelsWithoutResurrectingDeleted", { try pricingMergeSeedsNewModelsWithoutResurrectingDeleted() }),
            ("toolKindReportsCacheCreationOnlyForClaudeCode", { try toolKindReportsCacheCreationOnlyForClaudeCode() }),
            ("recordShowsCacheCreationOnlyForClaudeOrPositive", { try recordShowsCacheCreationOnlyForClaudeOrPositive() }),
            ("updateServiceComparesVersionsNumerically", { try updateServiceComparesVersionsNumerically() }),
            ("updateServiceParsesGitHubRelease", { try updateServiceParsesGitHubRelease() }),
            ("refreshCursorsMigratesModelColumnOnOldDatabase", { try await refreshCursorsMigratesModelColumnOnOldDatabase() }),
            ("openClawParserReadsUsageLine", { try openClawParserReadsUsageLine() }),
            ("zcodeParserReadsModelIoLine", { try zcodeParserReadsModelIoLine() }),
            ("hermesParserIncludesReasoningTokens", { try hermesParserIncludesReasoningTokens() }),
            ("hermesSQLiteAdapterUsesLatestMessageTimestamp", { try await hermesSQLiteAdapterUsesLatestMessageTimestamp() }),
            ("sqliteAdapterReadsWalModeDatabaseAfterWriterClosed", { try await sqliteAdapterReadsWalModeDatabaseAfterWriterClosed() }),
            ("openCodeParserReadsMessageRow", { try openCodeParserReadsMessageRow() }),
            ("openCodeParserReadsNestedTokensCacheShape", { try openCodeParserReadsNestedTokensCacheShape() }),
            ("openCodeParserSubtractsOpenAICachedInputFromInput", { try openCodeParserSubtractsOpenAICachedInputFromInput() }),
            ("qoderParserReadsMessageRow", { try qoderParserReadsMessageRow() }),
            ("qoderParserReadsFlatUsageWithCostObjectAndQuotedModel", { try qoderParserReadsFlatUsageWithCostObjectAndQuotedModel() }),
            ("qoderParserReadsNestedUsageAndBareModel", { try qoderParserReadsNestedUsageAndBareModel() }),
            ("qoderChinaEditionKeepsItsKeys", { try qoderChinaEditionKeepsItsKeys() }),
            ("qoderAdapterReadsBothEditions", { try await qoderAdapterReadsBothEditions() }),
            ("qoderCNMergeRelabelsStoredDataOnce", { try qoderCNMergeRelabelsStoredDataOnce() }),
            ("qoderParserUsesFallbackModelAndRealTokenShape", { try qoderParserUsesFallbackModelAndRealTokenShape() }),
            ("qoderAdapterResolvesModelFromChatRecord", { try await qoderAdapterResolvesModelFromChatRecord() }),
            ("qoderModelCatalogExtractsAliases", { try qoderModelCatalogExtractsAliases() }),
            ("persistentRepositoryKeepsHistoricalRecords", { try await persistentRepositoryKeepsHistoricalRecords() }),
            ("pricingPersistsInSQLite", { try pricingPersistsInSQLite() }),
            ("pricingCanBeDeleted", { try pricingCanBeDeleted() }),
            ("budgetsPersistInSQLite", { try budgetsPersistInSQLite() }),
            ("budgetProgressCanUseTokenOrCostMode", { try budgetProgressCanUseTokenOrCostMode() }),
            ("dashboardSnapshotFiltersBySearchAndToolWithStableBaseAggregates", { try dashboardSnapshotFiltersBySearchAndToolWithStableBaseAggregates() }),
            ("refreshIntervalProvidesOrderedCadences", { try refreshIntervalProvidesOrderedCadences() }),
            ("clearLocalDataNoOpsWhileRefreshing", { try await clearLocalDataNoOpsWhileRefreshing() }),
            ("rebuildKeepsRecordsWhoseLogsAreGone", { try await rebuildKeepsRecordsWhoseLogsAreGone() }),
            ("rebuildPrunesOnlyStaleRecordsFromRereadLogs", { try await rebuildPrunesOnlyStaleRecordsFromRereadLogs() }),
            ("rebuildKeepsRecordsFromRewrittenLogs", { try await rebuildKeepsRecordsFromRewrittenLogs() }),
            ("rebuildPruningRequiresAFullReadAndALandedUpsert", { try rebuildPruningRequiresAFullReadAndALandedUpsert() }),
            ("jsonlAdapterReportsOnlyFullyReadFiles", { try await jsonlAdapterReportsOnlyFullyReadFiles() }),
            ("jsonlAdapterReadsPastInvalidUTF8", { try await jsonlAdapterReadsPastInvalidUTF8() }),
            ("clearLocalDataKeepsASafetySnapshot", { try await clearLocalDataKeepsASafetySnapshot() }),
            ("safetyBackupsKeepOnlyTheNewest", { try safetyBackupsKeepOnlyTheNewest() }),
            ("backupRoundTripsEveryFieldExactly", { try backupRoundTripsEveryFieldExactly() }),
            ("backupImportNeverChangesExistingRecords", { try backupImportNeverChangesExistingRecords() }),
            ("backupRejectsForeignNewerAndTruncatedFiles", { try backupRejectsForeignNewerAndTruncatedFiles() }),
            ("backupKeepsRecordsOfUnknownTools", { try backupKeepsRecordsOfUnknownTools() }),
            ("storeRestoresFromSafetySnapshot", { try await storeRestoresFromSafetySnapshot() }),
            ("codexKeyIgnoresTheSessionFilesDirectory", { try codexKeyIgnoresTheSessionFilesDirectory() }),
            ("codexKeyIgnoresTheZstSuffix", { try codexKeyIgnoresTheZstSuffix() }),
            ("codexAdapterReadsCompressedSessionsOnce", { try await codexAdapterReadsCompressedSessionsOnce() }),
            ("codexForkTurnsAreKnownByTheirIds", { try codexForkTurnsAreKnownByTheirIds() }),
            ("codexAdapterSkipsAForksCopyOfItsParent", { try await codexAdapterSkipsAForksCopyOfItsParent() }),
            ("storeRemovesStoredCodexForkCopiesAfterASnapshot", { try await storeRemovesStoredCodexForkCopiesAfterASnapshot() }),
            ("codexKeyMigrationCollapsesArchivedDuplicates", { try codexKeyMigrationCollapsesArchivedDuplicates() }),
            ("codexKeyMigrationPlanDefersToCurrentRows", { try codexKeyMigrationPlanDefersToCurrentRows() }),
            ("backupImportRekeysOldCodexRecords", { try backupImportRekeysOldCodexRecords() }),
            ("zstdDecodesDeepSeekHarnessFramesAndRejectsDamage", { try zstdDecodesDeepSeekHarnessFramesAndRejectsDamage() }),
            ("deepSeekHarnessParserCountsMessagesAttemptsAndCompaction", { try deepSeekHarnessParserCountsMessagesAttemptsAndCompaction() }),
            ("deepSeekHarnessAdapterReadsNewestGenerationAndSkipsForkPrefix", { try await deepSeekHarnessAdapterReadsNewestGenerationAndSkipsForkPrefix() }),
            ("deepSeekHarnessAdapterResumesAtFrameBoundaries", { try await deepSeekHarnessAdapterResumesAtFrameBoundaries() }),
            ("deepSeekHarnessPricingIsSeededOnlyForANewlySeenTool", { try deepSeekHarnessPricingIsSeededOnlyForANewlySeenTool() }),
            ("repricingGivesFallbackPricedRecordsTheirRealPrice", { try repricingGivesFallbackPricedRecordsTheirRealPrice() }),
            ("storeRepricesFallbackRecordsAfterASnapshot", { try await storeRepricesFallbackRecordsAfterASnapshot() }),
            ("pricingCatalogHasOneRowPerToolAndModel", { try pricingCatalogHasOneRowPerToolAndModel() }),
            ("pricingCatalogPricesTheModelsToolsLog", { try pricingCatalogPricesTheModelsToolsLog() }),
            ("pricingCatalogVersionsMergeOnlyNewerRows", { try pricingCatalogVersionsMergeOnlyNewerRows() }),
            ("supersededDefaultPricesAreUpgraded", { try supersededDefaultPricesAreUpgraded() }),
            ("antigravityParserReadsUsageAttemptsAndModel", { try antigravityParserReadsUsageAttemptsAndModel() }),
            ("antigravityModelNamesDropTheThinkingLevel", { try antigravityModelNamesDropTheThinkingLevel() }),
            ("antigravityAdapterReadsDesktopAndCLIConversationsIncrementally", { try await antigravityAdapterReadsDesktopAndCLIConversationsIncrementally() }),
            ("antigravityPricingIsSeededForUpgradingUsers", { try antigravityPricingIsSeededForUpgradingUsers() }),
            ("syncMergesDevicesAndSettles", { try await syncMergesDevicesAndSettles() }),
            ("syncNeverChangesOwnRecords", { try await syncNeverChangesOwnRecords() }),
            ("syncRestoresClearedHistoryBeforePublishing", { try await syncRestoresClearedHistoryBeforePublishing() }),
            ("syncDropsRecordsTheirDeviceNoLongerPublishes", { try await syncDropsRecordsTheirDeviceNoLongerPublishes() }),
            ("syncIgnoresCutOffUploadsAndForeignFiles", { try await syncIgnoresCutOffUploadsAndForeignFiles() }),
            ("syncBringsBackWhatAnyDeviceStillHolds", { try await syncBringsBackWhatAnyDeviceStillHolds() }),
            ("syncRestoresRecordsLostWithoutARetraction", { try await syncRestoresRecordsLostWithoutARetraction() }),
            ("importGivesFallbackPricedRecordsThisMacsPrice", { try await importGivesFallbackPricedRecordsThisMacsPrice() }),
            ("fallbackRepairUsesOnlyDefaultPrices", { try fallbackRepairUsesOnlyDefaultPrices() }),
            ("repricingLeavesMirroredRecordsAlone", { try await repricingLeavesMirroredRecordsAlone() }),
            ("webDAVListingParsesNamesAndSizes", { try webDAVListingParsesNamesAndSizes() }),
            ("kimiParserReadsUsageRecords", { try kimiParserReadsUsageRecords() }),
            ("kimiAdapterReadsCLIAndDesktopAndCountsForksOnce", { try await kimiAdapterReadsCLIAndDesktopAndCountsForksOnce() }),
            ("miniMaxParserReadsUsageRows", { try miniMaxParserReadsUsageRows() }),
            ("miniMaxAdapterReadsRuntimeDatabaseIncrementally", { try await miniMaxAdapterReadsRuntimeDatabaseIncrementally() }),
            ("newToolsArePricedForUpgradingUsers", { try newToolsArePricedForUpgradingUsers() }),
            ("piParserReadsSessionEntries", { try piParserReadsSessionEntries() }),
            ("piSessionDirectoriesFollowPiSettings", { try piSessionDirectoriesFollowPiSettings() }),
            ("piAdapterCountsForksOnceAndResumesWithTheModel", { try await piAdapterCountsForksOnceAndResumesWithTheModel() }),
            ("jsonlCursorStopsWhereReadingStopped", { try await jsonlCursorStopsWhereReadingStopped() }),
            ("piIsPricedForUpgradingUsers", { try piIsPricedForUpgradingUsers() }),
            ("strixParserReadsRequestLines", { try strixParserReadsRequestLines() }),
            ("strixAdapterFindsRunsAndReadsOnlyFinishedLines", { try await strixAdapterFindsRunsAndReadsOnlyFinishedLines() }),
            ("modelDisplayNamesAreUnified", { try modelDisplayNamesAreUnified() }),
            ("modelBreakdownGroupsSpellingsAndSplitsByTool", { try modelBreakdownGroupsSpellingsAndSplitsByTool() }),
            ("modelShareSlicesFoldTheTailIntoOther", { try modelShareSlicesFoldTheTailIntoOther() }),
            ("usageTimesAreLocal24HourTimes", { try usageTimesAreLocal24HourTimes() })
        ]
        for check in checks {
            do {
                try await check.run()
            } catch {
                print("TokenScopeCoreTestsRunner: FAILED at \(check.name): \(error)")
                throw error
            }
        }
        print("TokenScopeCoreTestsRunner: \(checks.count) checks passed")
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw TestFailure(message) }
    }

    static func pricingEngineCalculatesInputOutputAndCacheCost() throws {
        let pricing = ModelPricing(tool: .hermes, model: "gpt-5.5", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 1)
        let cost = PricingEngine.estimate(inputTokens: 1_000_000, outputTokens: 500_000, cacheTokens: 250_000, pricing: pricing)
        try expect(abs(NSDecimalNumber(decimal: cost).doubleValue - 7.25) < 0.0001, "pricing cost mismatch")
    }

    static func dedupeUsesRequestIdWhenAvailable() throws {
        let key = Dedupe.makeKey(source: .hermes, requestId: "req_123", timestamp: Date(timeIntervalSince1970: 1), model: "m", inputTokens: 1, outputTokens: 2, cacheTokens: 3, rawSource: "raw")
        try expect(key == "Hermes::request::req_123", "request id dedupe mismatch")
    }

    static func dedupeFallbackIsStableForSamePayload() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = Dedupe.makeKey(source: .codeX, requestId: nil, timestamp: date, model: "m", inputTokens: 1, outputTokens: 2, cacheTokens: 3, rawSource: "raw")
        let second = Dedupe.makeKey(source: .codeX, requestId: nil, timestamp: date, model: "m", inputTokens: 1, outputTokens: 2, cacheTokens: 3, rawSource: "raw")
        try expect(first == second, "fallback dedupe is not stable")
        try expect(first.hasPrefix("CodeX::fallback::"), "fallback dedupe prefix mismatch")
    }

    static func maskingDoesNotExposeFullAPIKey() throws {
        let masked = Masking.maskAPIKey("sk-test-secret-abcd")
        try expect(masked == "sk--...abcd", "mask format mismatch")
        try expect(!masked.contains("secret"), "mask leaked secret segment")
    }

    static func aggregationFiltersToday() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let old = calendar.date(byAdding: .day, value: -2, to: now)!
        let records = [
            UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: now, inputTokens: 10, outputTokens: 20, cacheTokens: 5, estimatedCost: 1, rawSource: "1"),
            UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: old, inputTokens: 100, outputTokens: 200, cacheTokens: 50, estimatedCost: 10, rawSource: "2")
        ]
        let usage = AggregationEngine.aggregate(records: records, range: .today, now: now, calendar: calendar)
        try expect(usage.totalTokens == 35, "today aggregation total mismatch")
        try expect(NSDecimalNumber(decimal: usage.estimatedCost).doubleValue == 1, "today aggregation cost mismatch")
    }

    static func aggregationFiltersCustomDateRange() throws {
        let calendar = Calendar(identifier: .gregorian)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let inRange = calendar.date(byAdding: .day, value: 2, to: start)!
        let end = calendar.date(byAdding: .day, value: 3, to: start)!
        let outOfRange = calendar.date(byAdding: .day, value: 5, to: start)!
        let records = [
            UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: inRange, inputTokens: 10, outputTokens: 20, cacheTokens: 5, estimatedCost: 1, rawSource: "custom-1"),
            UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: outOfRange, inputTokens: 100, outputTokens: 200, cacheTokens: 50, estimatedCost: 10, rawSource: "custom-2")
        ]
        let usage = AggregationEngine.aggregate(records: records, range: .all, customRange: CustomDateRange(start: start, end: end), calendar: calendar)
        try expect(usage.totalTokens == 35, "custom range aggregation total mismatch")
        try expect(NSDecimalNumber(decimal: usage.estimatedCost).doubleValue == 1, "custom range aggregation cost mismatch")
    }

    static func aggregationCustomRangeIncludesEndDayButNotNextDay() throws {
        // Locks the custom-range boundary after the per-record→precomputed-bounds optimization:
        // the end day is inclusive through 23:59:59 and the next day is excluded.
        let calendar = Calendar(identifier: .gregorian)
        let startOfDay = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let earlyOnDay = startOfDay.addingTimeInterval(60 * 60)        // 01:00 same day → in
        let lateOnDay = startOfDay.addingTimeInterval(23 * 60 * 60)    // 23:00 same day → in
        let nextDay = startOfDay.addingTimeInterval(25 * 60 * 60)      // 01:00 next day → out
        let records = [
            UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: earlyOnDay, inputTokens: 10, outputTokens: 0, cacheTokens: 0, estimatedCost: 0, rawSource: "1"),
            UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: lateOnDay, inputTokens: 20, outputTokens: 0, cacheTokens: 0, estimatedCost: 0, rawSource: "2"),
            UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: nextDay, inputTokens: 100, outputTokens: 0, cacheTokens: 0, estimatedCost: 0, rawSource: "3")
        ]
        let usage = AggregationEngine.aggregate(records: records, range: .all, customRange: CustomDateRange(start: startOfDay, end: startOfDay), calendar: calendar)
        try expect(usage.totalTokens == 30, "custom range boundary mismatch (expected same-day 10+20, next day excluded)")
    }

    static func aggregationTracksRequestCountAndCacheCreation() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let records = [
            UsageRecord(source: .claudeCode, accountId: "a", apiKeyHash: "k", model: "m", timestamp: now, inputTokens: 10, outputTokens: 5, cacheTokens: 100, cacheCreationTokens: 30, estimatedCost: 0, rawSource: "1"),
            UsageRecord(source: .claudeCode, accountId: "a", apiKeyHash: "k", model: "m", timestamp: now, inputTokens: 20, outputTokens: 8, cacheTokens: 50, cacheCreationTokens: 20, estimatedCost: 0, rawSource: "2")
        ]
        let usage = AggregationEngine.aggregate(records: records, range: .today, now: now)
        try expect(usage.requestCount == 2, "request count should equal number of records")
        try expect(usage.cacheCreationTokens == 50, "cache creation sum mismatch")
        try expect(usage.cacheReadTokens == 100, "cache read (derived) sum mismatch")
    }

    static func budgetAlertLevels() throws {
        try expect(BudgetEngine.alertLevel(progress: 0.5) == .normal, "normal budget mismatch")
        try expect(BudgetEngine.alertLevel(progress: 0.8) == .warning, "warning budget mismatch")
        try expect(BudgetEngine.alertLevel(progress: 1.0) == .exceeded, "exceeded budget mismatch")
    }

    static func exportRedactsIdentifiersByDefault() throws {
        let record = UsageRecord(source: .claudeCode, accountId: "account", apiKeyHash: "sk-...abcd", model: "claude", timestamp: Date(timeIntervalSince1970: 0), inputTokens: 1, outputTokens: 2, cacheTokens: 3, estimatedCost: 0.1, rawSource: "raw")
        let csv = try ExportService.export(records: [record], format: .csv, includeIdentifiers: false)
        try expect(csv.contains("redacted"), "export did not redact identifiers")
        try expect(!csv.contains(",account,"), "export leaked account")
    }

    static func repositoryDeduplicatesRecords() async throws {
        let repository = UsageRepository()
        let first = UsageRecord(source: .openClaw, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(), inputTokens: 1, outputTokens: 1, cacheTokens: 0, requestId: "same", rawSource: "raw")
        let second = UsageRecord(source: .openClaw, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(), inputTokens: 2, outputTokens: 2, cacheTokens: 0, requestId: "same", rawSource: "raw")
        await repository.upsert([first, second])
        let all = await repository.all()
        try expect(all.count == 1, "repository did not dedupe")
        try expect(all[0].totalTokens == 4, "repository did not keep latest record")
    }
    static func claudeParserReadsUsageLine() throws {
        let line = """
        {"type":"assistant","uuid":"u1","timestamp":"2026-05-11T19:59:41.206Z","message":{"id":"m1","model":"claude-sonnet-4.5","usage":{"input_tokens":10,"output_tokens":20,"cache_creation_input_tokens":3,"cache_read_input_tokens":4}}}
        """
        let record = LocalUsageParser.parseClaudeLine(line, filePath: "/tmp/claude.jsonl", pricing: [])
        try expect(record?.source == .claudeCode, "claude source mismatch")
        try expect(record?.inputTokens == 10, "claude input mismatch")
        try expect(record?.outputTokens == 20, "claude output mismatch")
        try expect(record?.cacheTokens == 7, "claude cache mismatch")
    }

    static func claudeParserDoesNotDoubleCountCacheCreation() throws {
        // `cache_creation_input_tokens` (2170) equals the sum of the `cache_creation.ephemeral_*`
        // breakdown, so cache must be 2170 + cache_read (16218) = 18388 — not 2170 + 16218 + 2170.
        let line = """
        {"type":"assistant","uuid":"u2","timestamp":"2026-05-11T19:59:41.206Z","message":{"id":"m2","model":"claude-sonnet-4.5","usage":{"input_tokens":2,"output_tokens":10,"cache_creation_input_tokens":2170,"cache_read_input_tokens":16218,"cache_creation":{"ephemeral_5m_input_tokens":2170,"ephemeral_1h_input_tokens":0}}}}
        """
        let record = LocalUsageParser.parseClaudeLine(line, filePath: "/tmp/claude.jsonl", pricing: [])
        try expect(record?.cacheTokens == 18388, "claude cache double-counted cache_creation breakdown")
        try expect(record?.totalTokens == 2 + 10 + 18388, "claude total mismatch after cache fix")
        try expect(record?.cacheCreationTokens == 2170, "claude cache creation portion mismatch")
        try expect(record?.cacheReadTokens == 16218, "claude cache read portion mismatch")
    }

    static func codexParserReadsTokenCountLine() throws {
        // Codex: total_tokens == input_tokens + output_tokens, with cached_input_tokens a subset
        // of input and reasoning_output_tokens a subset of output. The disjoint buckets are
        // input = 17 - 7 = 10, output = 3 (already includes reasoning), cache = 7, total = 20.
        let line = """
        {"timestamp":"2026-04-18T15:41:12.238Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3,"reasoning_output_tokens":2,"total_tokens":20}}}}
        """
        let record = LocalUsageParser.parseCodexLine(line, filePath: "/tmp/codex.jsonl", pricing: [])
        try expect(record?.source == .codeX, "codex source mismatch")
        try expect(record?.inputTokens == 10, "codex input mismatch (cached must be split out of input)")
        try expect(record?.outputTokens == 3, "codex output mismatch (reasoning must not be added on top)")
        try expect(record?.cacheTokens == 7, "codex cache mismatch")
        try expect(record?.totalTokens == 20, "codex total must equal input_tokens + output_tokens")
        try expect(record?.cacheCreationTokens == 0, "codex cached tokens are reads, not creation")
        try expect(record?.cacheReadTokens == 7, "codex cache read mismatch")
    }

    static func codexParserExtractsModelFromTurnContext() throws {
        // Codex usage (`token_count`) events name no model; the active model is announced in a
        // preceding `turn_context` line. The adapter tracks it and threads it into the record —
        // previously every Codex record was the hardcoded "codex".
        let turnContext = """
        {"timestamp":"2026-06-13T16:45:32.008Z","type":"turn_context","payload":{"turn_id":"t1","model":"gpt-5.5","effort":"high"}}
        """
        let tokenLine = """
        {"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3,"total_tokens":20}}}}
        """
        try expect(LocalUsageParser.codexModel(fromLine: turnContext) == "gpt-5.5", "model not extracted from turn_context")
        try expect(LocalUsageParser.codexModel(fromLine: tokenLine) == nil, "token_count line must not be treated as turn_context")
        try expect(LocalUsageParser.parseCodexLine(tokenLine, filePath: "/tmp/codex.jsonl", pricing: [], model: "gpt-5.5")?.model == "gpt-5.5", "threaded model did not land on record")
        try expect(LocalUsageParser.parseCodexLine(tokenLine, filePath: "/tmp/codex.jsonl", pricing: [])?.model == "codex", "missing model must fall back to codex")
    }

    static func codexAdapterThreadsModelAndSurvivesIncrementalResume() async throws {
        // End-to-end through the real .codeX adapter: the model is announced once in a turn_context
        // line and must land on the token_count records that follow it (the stateful LineContext
        // threading). Critically, an incremental refresh that resumes AFTER the turn_context — but
        // before later token_counts of the same turn are appended — must still stamp the real model
        // (recovered from the persisted cursor), not regress to "codex".
        let turnContext = #"{"timestamp":"2026-06-13T16:45:32.000Z","type":"turn_context","payload":{"turn_id":"t1","model":"gpt-5.5"}}"#
        let tokenA = #"{"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3,"total_tokens":20}}}}"#
        let tokenB = #"{"timestamp":"2026-06-13T16:46:10.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":25,"cached_input_tokens":5,"output_tokens":4,"total_tokens":29}}}}"#

        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-codex-\(UUID().uuidString).jsonl")
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-codex-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: dbURL)
            try? FileManager.default.removeItem(atPath: dbURL.path + "-wal")
            try? FileManager.default.removeItem(atPath: dbURL.path + "-shm")
        }
        let adapter = AdapterRegistry.defaultAdapters()[.codeX]!
        let source = UsageSource(tool: .codeX, name: "Codex Test", accountId: "acc", apiKeyIdentity: "id", localLogPath: fileURL.path)
        let repo = PersistentUsageRepository(dbURL: dbURL)

        // First incremental pass: turn_context + one token_count.
        try (turnContext + "\n" + tokenA + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        let first = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(first.count == 1, "codex adapter should read the first token_count")
        try expect(first[0].model == "gpt-5.5", "codex adapter did not thread turn_context model onto the record")

        // Append a later token_count of the same turn (no new turn_context) and resume incrementally.
        try (turnContext + "\n" + tokenA + "\n" + tokenB + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        let second = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(second.count == 1, "incremental resume should read only the appended token_count")
        try expect(second[0].model == "gpt-5.5", "incremental resume lost the model and fell back to codex")

        // A full scan with no cursor store recovers the model purely from the inline turn_context.
        let full = try await adapter.refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(full.count == 2, "full scan should read both token_counts")
        try expect(full.allSatisfy { $0.model == "gpt-5.5" }, "full scan records should all carry the real model")
    }

    static func pricingMergeSeedsNewModelsWithoutResurrectingDeleted() throws {
        // Fix B: on a parser-version bump only the genuinely-new models are seeded. User-edited rows
        // keep their values, and a default the user deleted (not in the new-models allowlist) is NOT
        // resurrected. Lookups are case-insensitive on the model name.
        let userEdited = ModelPricing(tool: .codeX, model: "GPT-5.1-Codex", inputPerMillion: 99, outputPerMillion: 99, cachePerMillion: 9)
        // Existing table has the user-edited row but is missing the new gpt-5.4 models AND a
        // previously-deleted default (gpt-5-mini).
        let existing = [userEdited]
        let merged = UsageStore.pricingByAddingMissingDefaults(UsageStore.modelsAddedInParserV4, to: existing, from: UsageStore.defaultPricing())
        try expect(merged.contains { $0.tool == .codeX && $0.model == "gpt-5.5" }, "merge did not add new gpt-5.5")
        try expect(merged.contains { $0.tool == .codeX && $0.model == "gpt-5.4" }, "merge did not add new gpt-5.4")
        try expect(merged.contains { $0.tool == .codeX && $0.model == "gpt-5.4-mini" }, "merge did not add new gpt-5.4-mini")
        try expect(merged.first { $0.model == "GPT-5.1-Codex" }?.inputPerMillion == 99, "merge overwrote a user-edited row")
        try expect(!merged.contains { $0.model.lowercased() == "gpt-5.1-codex" && $0.inputPerMillion != 99 }, "merge resurrected the case-variant default over the user edit")
        try expect(!merged.contains { $0.model == "gpt-5-mini" }, "merge resurrected a deleted default not in the allowlist")
        // Idempotent: re-running adds nothing.
        let again = UsageStore.pricingByAddingMissingDefaults(UsageStore.modelsAddedInParserV4, to: merged, from: UsageStore.defaultPricing())
        try expect(again.count == merged.count, "merge is not idempotent")
    }

    static func toolKindReportsCacheCreationOnlyForClaudeCode() throws {
        // Only Claude Code (Anthropic) reports cache creation as a distinct billed category; every
        // other tool's cache-write is absent or left 0 by its provider, so the UI shows N/A there.
        try expect(ToolKind.claudeCode.reportsCacheCreation, "Claude Code must report cache creation")
        for tool in [ToolKind.codeX, .hermes, .openClaw, .openCode, .qoder, .zCode, .deepSeekHarness, .antigravity, .miniMaxCode, .kimiCode, .pi, .strix] {
            try expect(tool.reportsCacheCreation == false, "\(tool.rawValue) must not be marked as reporting cache creation")
        }
    }

    static func recordShowsCacheCreationOnlyForClaudeOrPositive() throws {
        // The Usage table renders cache creation as "N/A" instead of a misleading 0 for every tool
        // except Claude Code: those tools emit cache reads with no matching writes, so a 0 means
        // "not reported". Claude's value is always shown (it reports cache creation accurately), and
        // a genuine non-zero from any tool is always shown.
        func record(_ tool: ToolKind, cacheCreation: Int) -> UsageRecord {
            UsageRecord(source: tool, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(), inputTokens: 1, outputTokens: 1, cacheTokens: max(cacheCreation, 10), cacheCreationTokens: cacheCreation, rawSource: "r")
        }
        try expect(record(.claudeCode, cacheCreation: 0).showsCacheCreation, "Claude Code shows its cache creation even when 0")
        try expect(record(.claudeCode, cacheCreation: 5).showsCacheCreation, "Claude Code shows a non-zero cache creation")
        for tool in [ToolKind.codeX, .hermes, .openClaw, .openCode, .qoder, .zCode, .deepSeekHarness, .antigravity, .miniMaxCode, .kimiCode, .pi, .strix] {
            try expect(record(tool, cacheCreation: 0).showsCacheCreation == false, "\(tool.rawValue) with 0 cache creation must read N/A")
            try expect(record(tool, cacheCreation: 7).showsCacheCreation, "\(tool.rawValue) with real cache creation must still show the number")
        }
    }

    static func updateServiceComparesVersionsNumerically() throws {
        // Dotted numeric compare: "1.1.10" must beat "1.1.9" (plain string compare would not),
        // a "v" prefix is tolerated, and missing components count as 0.
        try expect(UpdateService.compare("1.1.10", "1.1.9") == .orderedDescending, "1.1.10 should be newer than 1.1.9")
        try expect(UpdateService.compare("1.1.5", "1.1.5") == .orderedSame, "equal versions mismatch")
        try expect(UpdateService.compare("v1.2.0", "1.2") == .orderedSame, "missing trailing component should be 0 and v-prefix tolerated")
        try expect(UpdateService.isUpdateAvailable(latest: "1.1.6", current: "1.1.5"), "1.1.6 should be offered over 1.1.5")
        try expect(!UpdateService.isUpdateAvailable(latest: "1.1.5", current: "1.1.5"), "same version must not offer an update")
        try expect(!UpdateService.isUpdateAvailable(latest: "1.1.5", current: "1.2.0"), "older release must not offer an update")
    }

    static func updateServiceParsesGitHubRelease() throws {
        let json = """
        {"tag_name":"v1.1.6","html_url":"https://github.com/o/r/releases/tag/v1.1.6","body":"notes here",
         "assets":[
           {"name":"TokenScope-1.1.6.dmg","browser_download_url":"https://example.com/TokenScope-1.1.6.dmg"},
           {"name":"TokenScope-1.1.6-macOS.zip","browser_download_url":"https://example.com/TokenScope-1.1.6-macOS.zip"}
         ]}
        """
        let release = UpdateService.parseRelease(Data(json.utf8))
        try expect(release?.tagName == "v1.1.6", "tag mismatch")
        try expect(release?.version == "1.1.6", "version should strip the v prefix")
        try expect(release?.zipURL?.absoluteString == "https://example.com/TokenScope-1.1.6-macOS.zip", "should pick the macOS zip asset, not the dmg")
        try expect(release?.htmlURL != nil, "html url missing")
        try expect(release?.notes == "notes here", "notes missing")
        try expect(UpdateService.parseRelease(Data("not json".utf8)) == nil, "invalid payload should parse to nil")
    }

    static func refreshCursorsMigratesModelColumnOnOldDatabase() async throws {
        // Fix A migration: a pre-existing refresh_cursors table without the `model` column must gain
        // it on open (ALTER TABLE) without error, with pre-migration rows reading back a nil model
        // and new reads/writes of the model working.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-curmig-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(atPath: url.path + "-wal")
            try? FileManager.default.removeItem(atPath: url.path + "-shm")
        }
        do {
            let db = try SQLiteTestDB(path: url.path)
            try db.exec("""
            CREATE TABLE refresh_cursors (
                source TEXT NOT NULL, raw_source TEXT NOT NULL, position REAL NOT NULL,
                updated_at REAL NOT NULL, PRIMARY KEY (source, raw_source)
            );
            INSERT INTO refresh_cursors (source, raw_source, position, updated_at)
            VALUES ('CodeX', '/tmp/x.jsonl', 10, 0);
            """)
        } // writer closed
        let repo = PersistentUsageRepository(dbURL: url)
        try expect(repo.refreshCursorModel(source: .codeX, rawSource: "/tmp/x.jsonl") == nil, "pre-migration row should have a nil model")
        repo.setRefreshCursor(source: .codeX, rawSource: "/tmp/x.jsonl", position: 20, model: "gpt-5.5")
        try expect(repo.refreshCursorModel(source: .codeX, rawSource: "/tmp/x.jsonl") == "gpt-5.5", "model not persisted after migration")
        try expect(repo.refreshCursor(source: .codeX, rawSource: "/tmp/x.jsonl") == 20, "position not preserved across model write")
    }

    static func exportRedactsRawSourceWhenIdentifiersExcluded() throws {
        // A "redacted" export (identifiers off) must not leak the local file path / username that
        // rawSource carries, nor the account id; including identifiers keeps the real rawSource.
        let record = UsageRecord(source: .claudeCode, accountId: "acct-secret", apiKeyHash: "key-secret", model: "m", timestamp: Date(timeIntervalSince1970: 1_700_000_000), inputTokens: 1, outputTokens: 1, cacheTokens: 0, estimatedCost: 0, rawSource: "/Users/somebody/.claude/projects/secret/x.jsonl")
        // Match on slash-free substrings: JSONEncoder escapes "/" as "\/", so checking the literal
        // path would be brittle; the username and account id are unambiguous either way.
        let redacted = try ExportService.export(records: [record], format: .json, includeIdentifiers: false)
        try expect(!redacted.contains("somebody"), "redacted export leaked the local path in rawSource")
        try expect(!redacted.contains("acct-secret"), "redacted export leaked the account id")
        try expect(redacted.contains("redacted"), "redacted export should mark withheld fields")
        let full = try ExportService.export(records: [record], format: .json, includeIdentifiers: true)
        try expect(full.contains("somebody"), "identifier-included export should keep rawSource")
    }

    static func codexParserSkipsCumulativeOnlyTokenCount() throws {
        // An event carrying only the session-cumulative total must be skipped, not counted as one
        // request's usage (which would over-count); a per-event last_token_usage is still counted.
        let totalOnly = #"{"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":9999,"output_tokens":8888,"total_tokens":18887}}}}"#
        try expect(LocalUsageParser.parseCodexLine(totalOnly, filePath: "/tmp/c.jsonl", pricing: []) == nil, "codex should skip a cumulative-only token_count")
        let withLast = #"{"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3,"total_tokens":20}}}}"#
        try expect(LocalUsageParser.parseCodexLine(withLast, filePath: "/tmp/c.jsonl", pricing: []) != nil, "codex should count a per-event last_token_usage")
    }

    static func zcodeParserReadsModelIoLine() throws {
        // Real ZCode shape: response.usage.inputTokens already includes cache read+write, so it must
        // be split out (8606 - 8064 = 542). The model name is the real one (GLM-5.2), no alias.
        let line = """
        {"type":"model_io","requestId":"req-1","attempt":1,"sessionId":"sess-1","completedAt":"2026-06-21T18:38:46.993Z","model":{"modelId":"GLM-5.2","providerId":"builtin:bigmodel"},"response":{"modelId":"GLM-5.2","usage":{"inputTokens":8606,"outputTokens":95,"totalTokens":8701,"cacheReadTokens":8064,"cacheWriteTokens":0}}}
        """
        let record = LocalUsageParser.parseZCodeLine(line, filePath: "/tmp/zcode/model-io-x.jsonl", pricing: [])
        try expect(record?.source == .zCode, "zcode source mismatch")
        try expect(record?.model == "GLM-5.2", "zcode model mismatch")
        try expect(record?.accountId == "sess-1", "zcode session mismatch")
        try expect(record?.apiKeyHash == "builtin:bigmodel", "zcode provider mismatch")
        try expect(record?.inputTokens == 542, "zcode input must exclude cache (8606-8064)")
        try expect(record?.outputTokens == 95, "zcode output mismatch")
        try expect(record?.cacheTokens == 8064, "zcode cache mismatch")
        try expect(record?.cacheReadTokens == 8064, "zcode cache read mismatch")
        try expect(record?.cacheCreationTokens == 0, "zcode cache write mismatch")
        try expect(record?.totalTokens == 8701, "zcode total mismatch")
        // Non-model_io lines produce nothing.
        try expect(LocalUsageParser.parseZCodeLine("{\"type\":\"other\"}", filePath: "x", pricing: []) == nil, "zcode must ignore non-model_io")
    }

    static func openClawParserReadsUsageLine() throws {
        let line = """
        {"type":"message","id":"o1","timestamp":"2026-04-28T12:19:08.945Z","message":{"role":"assistant","provider":"micu","model":"gpt-5.4","usage":{"input":11,"output":22,"cacheRead":3,"cacheWrite":4,"totalTokens":40,"cost":{"total":0.123}}}}
        """
        let record = LocalUsageParser.parseOpenClawLine(line, filePath: "/tmp/openclaw.jsonl", pricing: [])
        try expect(record?.source == .openClaw, "openclaw source mismatch")
        try expect(record?.inputTokens == 11, "openclaw input mismatch")
        try expect(record?.outputTokens == 22, "openclaw output mismatch")
        try expect(record?.cacheTokens == 7, "openclaw cache mismatch")
        try expect(abs(NSDecimalNumber(decimal: record?.estimatedCost ?? 0).doubleValue - 0.123) < 0.0001, "openclaw cost mismatch")
    }

    static func hermesParserIncludesReasoningTokens() throws {
        let record = LocalUsageParser.parseHermesSessionRow(id: "h1", source: "webui", userId: "u1", model: "gpt-5.5", activityAt: 1_777_777_777, input: 10, output: 20, cacheRead: 3, cacheWrite: 4, reasoning: 5, cost: nil, provider: "provider", pricing: [])
        try expect(record?.source == .hermes, "hermes source mismatch")
        try expect(record?.inputTokens == 10, "hermes input mismatch")
        try expect(record?.outputTokens == 25, "hermes reasoning tokens not included in output")
        try expect(record?.cacheTokens == 7, "hermes cache mismatch")
        try expect(record?.totalTokens == 42, "hermes total mismatch")
    }

    static func hermesSQLiteAdapterUsesLatestMessageTimestamp() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-hermes-adapter-test-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(atPath: url.path + "-wal")
            try? FileManager.default.removeItem(atPath: url.path + "-shm")
        }
        let db = try SQLiteTestDB(path: url.path)
        try db.exec("""
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY,
            source TEXT NOT NULL,
            user_id TEXT,
            model TEXT,
            started_at REAL NOT NULL,
            ended_at REAL,
            input_tokens INTEGER DEFAULT 0,
            output_tokens INTEGER DEFAULT 0,
            cache_read_tokens INTEGER DEFAULT 0,
            cache_write_tokens INTEGER DEFAULT 0,
            reasoning_tokens INTEGER DEFAULT 0,
            estimated_cost_usd REAL,
            billing_provider TEXT
        );
        CREATE TABLE messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL REFERENCES sessions(id),
            role TEXT NOT NULL,
            timestamp REAL NOT NULL,
            token_count INTEGER
        );
        INSERT INTO sessions (id, source, user_id, model, started_at, ended_at, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens, estimated_cost_usd, billing_provider)
        VALUES ('s1', 'webui', 'u1', 'gpt-5.5', 1779374334, NULL, 100, 20, 3, 4, 5, NULL, 'provider');
        INSERT INTO messages (session_id, role, timestamp, token_count)
        VALUES ('s1', 'assistant', 1779493000, NULL);
        """)
        let adapter = HermesSQLiteUsageAdapter()
        let source = UsageSource(tool: .hermes, name: "Hermes Test", accountId: "u1", apiKeyIdentity: "provider", localLogPath: url.path)
        let records = try await adapter.refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(records.count == 1, "hermes sqlite adapter did not read session")
        try expect(records[0].timestamp.timeIntervalSince1970 == 1779493000, "hermes sqlite adapter did not use latest message timestamp")
        try expect(records[0].outputTokens == 25, "hermes sqlite adapter did not include reasoning tokens")
        try expect(records[0].totalTokens == 132, "hermes sqlite adapter total mismatch")
    }

    static func sqliteAdapterReadsWalModeDatabaseAfterWriterClosed() async throws {
        // Reproduces the OpenCode/Hermes under-counting bug: a WAL-mode database whose -wal/-shm
        // sidecars were removed on clean close could not be opened with a plain read-only handle,
        // so the adapter silently returned zero rows. Exercised end-to-end through the adapter.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-hermes-wal-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(atPath: url.path + "-wal")
            try? FileManager.default.removeItem(atPath: url.path + "-shm")
        }
        do {
            let db = try SQLiteTestDB(path: url.path)
            try db.exec("PRAGMA journal_mode=WAL;")
            try db.exec("""
            CREATE TABLE sessions (
                id TEXT PRIMARY KEY, source TEXT NOT NULL, user_id TEXT, model TEXT,
                started_at REAL NOT NULL, ended_at REAL,
                input_tokens INTEGER DEFAULT 0, output_tokens INTEGER DEFAULT 0,
                cache_read_tokens INTEGER DEFAULT 0, cache_write_tokens INTEGER DEFAULT 0,
                reasoning_tokens INTEGER DEFAULT 0, estimated_cost_usd REAL, billing_provider TEXT
            );
            CREATE TABLE messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL,
                role TEXT NOT NULL, timestamp REAL NOT NULL, token_count INTEGER
            );
            INSERT INTO sessions (id, source, user_id, model, started_at, ended_at, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens, estimated_cost_usd, billing_provider)
            VALUES ('s1', 'webui', 'u1', 'gpt-5.5', 1779374334, NULL, 100, 20, 3, 4, 0, NULL, 'provider');
            """)
        } // writer closed here
        // macOS's SQLite keeps the -wal/-shm sidecars after a clean close, but the tools that write
        // these databases (Qoder, OpenCode) ship their own SQLite, which removes them. Remove them
        // so the read really meets a WAL database without sidecars.
        try? FileManager.default.removeItem(atPath: url.path + "-wal")
        try? FileManager.default.removeItem(atPath: url.path + "-shm")
        let adapter = HermesSQLiteUsageAdapter()
        let source = UsageSource(tool: .hermes, name: "Hermes WAL", accountId: "u1", apiKeyIdentity: "provider", localLogPath: url.path)
        let records = try await adapter.refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(records.count == 1, "hermes adapter dropped a WAL-mode database opened read-only")
        try expect(records[0].totalTokens == 127, "hermes WAL record token mismatch")
    }

    static func openCodeParserReadsMessageRow() throws {
        let data = """
        {"id":"msg_1","providerID":"anthropic","modelID":"claude-sonnet-4","role":"assistant","usage":{"inputTokens":31,"outputTokens":41,"cacheReadTokens":5,"cacheWriteTokens":7,"cost":0.234}}
        """
        let record = LocalUsageParser.parseOpenCodeMessageRow(id: "row_1", sessionId: "ses_1", timeCreated: 1_777_777_777_000, data: data, rawSource: "/tmp/opencode.db:message", pricing: [])
        try expect(record?.source == .openCode, "opencode source mismatch")
        try expect(record?.accountId == "ses_1", "opencode session mismatch")
        try expect(record?.apiKeyHash == "anthropic", "opencode provider mismatch")
        try expect(record?.model == "claude-sonnet-4", "opencode model mismatch")
        try expect(record?.inputTokens == 31, "opencode input mismatch")
        try expect(record?.outputTokens == 41, "opencode output mismatch")
        try expect(record?.cacheTokens == 12, "opencode cache mismatch")
        try expect(record?.cacheCreationTokens == 7, "opencode cache creation (write) mismatch")
        try expect(record?.cacheReadTokens == 5, "opencode cache read mismatch")
        try expect(abs(NSDecimalNumber(decimal: record?.estimatedCost ?? 0).doubleValue - 0.234) < 0.0001, "opencode cost mismatch")
    }

    static func openCodeParserReadsNestedTokensCacheShape() throws {
        let data = """
        {"role":"assistant","modelID":"gpt-5.5","providerID":"xomodel-opencode-gpt","tokens":{"total":9807,"input":299,"output":292,"reasoning":11,"cache":{"write":13,"read":9216}},"time":{"created":1778759081253,"completed":1778759095240},"finish":"stop"}
        """
        let record = LocalUsageParser.parseOpenCodeMessageRow(id: "row_nested", sessionId: "ses_nested", timeCreated: 1_778_759_081_253, data: data, rawSource: "/tmp/opencode.db:message", pricing: [])
        try expect(record?.source == .openCode, "opencode nested source mismatch")
        try expect(record?.apiKeyHash == "xomodel-opencode-gpt", "opencode nested provider mismatch")
        try expect(record?.model == "gpt-5.5", "opencode nested model mismatch")
        try expect(record?.inputTokens == 299, "opencode nested input mismatch")
        try expect(record?.outputTokens == 303, "opencode nested output+reasoning mismatch")
        try expect(record?.cacheTokens == 9229, "opencode nested cache mismatch")
        try expect(record?.totalTokens == 9831, "opencode nested total mismatch")
    }

    static func openCodeParserSubtractsOpenAICachedInputFromInput() throws {
        // OpenAI-style payload routed through OpenCode: cached_input_tokens is a SUBSET of input, so
        // it must be subtracted (120-30=90) and not double-counted in both input and cache.
        let data = """
        {"role":"assistant","modelID":"gpt-5.1-codex","providerID":"openai","usage":{"input_tokens":120,"output_tokens":48,"cached_input_tokens":30,"reasoning_output_tokens":8}}
        """
        let record = LocalUsageParser.parseOpenCodeMessageRow(id: "row_oa", sessionId: "ses_oa", timeCreated: 1_777_000_000_000, data: data, rawSource: "/tmp/opencode.db:message", pricing: [])
        try expect(record?.source == .openCode, "opencode openai source mismatch")
        try expect(record?.model == "gpt-5.1-codex", "opencode openai model mismatch")
        try expect(record?.apiKeyHash == "openai", "opencode openai provider mismatch")
        try expect(record?.inputTokens == 90, "opencode openai input must subtract cached subset")
        try expect(record?.outputTokens == 56, "opencode openai output+reasoning mismatch")
        try expect(record?.cacheTokens == 30, "opencode openai cache mismatch")
        try expect(record?.cacheReadTokens == 30, "opencode openai cache read mismatch")
        try expect(record?.totalTokens == 176, "opencode openai total must not double-count cached tokens")
    }

    static func qoderParserReadsMessageRow() throws {
        // Flat OpenAI-style token_info + JSON model_info: cached_input_tokens is a SUBSET of input
        // (so it's subtracted from input: 120-30=90), reasoning folds into output, provider comes
        // from model_info. Total must NOT double-count the cached tokens.
        let tokenInfo = """
        {"input_tokens":120,"output_tokens":48,"cached_input_tokens":30,"reasoning_output_tokens":8}
        """
        let modelInfo = """
        {"model":"claude-sonnet-4","provider":"anthropic"}
        """
        let record = LocalUsageParser.parseQoderMessageRow(id: "m1", sessionId: "s1", tokenInfo: tokenInfo, modelInfo: modelInfo, gmtCreate: 1_777_000_000_000, rawSource: "/tmp/qoder.db:chat_message", pricing: [])
        try expect(record?.source == .qoder, "qoder source mismatch")
        try expect(record?.accountId == "s1", "qoder session mismatch")
        try expect(record?.apiKeyHash == "anthropic", "qoder provider mismatch")
        try expect(record?.model == "claude-sonnet-4", "qoder model mismatch")
        try expect(record?.inputTokens == 90, "qoder input mismatch (cached_input subset must be subtracted)")
        try expect(record?.outputTokens == 56, "qoder output+reasoning mismatch")
        try expect(record?.cacheTokens == 30, "qoder cache mismatch")
        try expect(record?.cacheCreationTokens == 0, "qoder cache creation (write) should be 0 for read-only cache")
        try expect(record?.cacheReadTokens == 30, "qoder cache read mismatch")
        try expect(record?.totalTokens == 176, "qoder total must not double-count cached tokens")
    }

    static func qoderParserReadsFlatUsageWithCostObjectAndQuotedModel() throws {
        // Flat token_info carrying a nested cost breakdown must NOT be dropped (the cost object must
        // not shadow the flat token counts); cache.read/write are disjoint from input; model_info is
        // a JSON-encoded (quoted) scalar string that must be unquoted.
        let tokenInfo = """
        {"input_tokens":100,"output_tokens":50,"cache":{"read":30,"write":10},"cost":{"total":0.5}}
        """
        let record = LocalUsageParser.parseQoderMessageRow(id: "m3", sessionId: "s3", tokenInfo: tokenInfo, modelInfo: "\"qwen-max\"", gmtCreate: 1_777_000_002_000, rawSource: "/tmp/qoder.db:chat_message", pricing: [])
        try expect(record?.source == .qoder, "qoder flat-cost source mismatch")
        try expect(record?.model == "qwen-max", "qoder quoted model should be unquoted")
        try expect(record?.apiKeyHash == "local-qoder", "qoder flat-cost provider fallback mismatch")
        try expect(record?.inputTokens == 100, "qoder flat-cost input mismatch (cache.read is disjoint, not a subset)")
        try expect(record?.outputTokens == 50, "qoder flat-cost output mismatch")
        try expect(record?.cacheTokens == 40, "qoder flat-cost cache mismatch")
        try expect(record?.cacheCreationTokens == 10, "qoder flat-cost cache write mismatch")
        try expect(record?.cacheReadTokens == 30, "qoder flat-cost cache read mismatch")
        try expect(record?.totalTokens == 190, "qoder flat-cost total mismatch")
        try expect(abs(NSDecimalNumber(decimal: record?.estimatedCost ?? 0).doubleValue - 0.5) < 0.0001, "qoder nested cost.total mismatch")
    }

    static func qoderParserUsesFallbackModelAndRealTokenShape() throws {
        // Real Qoder shape: model_info is empty, so the model comes from the adapter's fallback
        // (chat_record.modelConfig.key). token_info uses prompt/completion/cached, where cached is a
        // subset of prompt and must be subtracted (40502-36323=4179).
        let tokenInfo = """
        {"prompt_tokens":40502,"completion_tokens":328,"cached_tokens":36323,"max_input_tokens":0}
        """
        let record = LocalUsageParser.parseQoderMessageRow(id: "a1", sessionId: "s1", tokenInfo: tokenInfo, modelInfo: "", gmtCreate: 1_777_000_000_000, fallbackModel: "qmodel_latest", rawSource: "/tmp/qoder.db:chat_message", pricing: [])
        try expect(record?.model == "qmodel_latest", "qoder fallback model not used when model_info empty")
        try expect(record?.inputTokens == 4179, "qoder real-shape input (prompt - cached) mismatch")
        try expect(record?.outputTokens == 328, "qoder real-shape output mismatch")
        try expect(record?.cacheTokens == 36323, "qoder real-shape cache mismatch")
        try expect(record?.cacheReadTokens == 36323, "qoder real-shape cache read mismatch")
        try expect(record?.cacheCreationTokens == 0, "qoder real-shape cache write mismatch")
        try expect(record?.totalTokens == 40830, "qoder real-shape total mismatch")
        // model_info, when present, still wins over the fallback.
        let withInfo = LocalUsageParser.parseQoderMessageRow(id: "a2", sessionId: "s1", tokenInfo: tokenInfo, modelInfo: "{\"model\":\"claude-x\"}", gmtCreate: 1_777_000_000_000, fallbackModel: "qmodel_latest", rawSource: "/tmp/qoder.db:chat_message", pricing: [])
        try expect(withInfo?.model == "claude-x", "model_info should win over fallback model")
        // Qoder's own model_info shape {"model_key":...} is recognized directly (seen in real data).
        let mk = LocalUsageParser.parseQoderMessageRow(id: "a3", sessionId: "s1", tokenInfo: tokenInfo, modelInfo: "{\"model_key\":\"qmodel_x\"}", gmtCreate: 1_777_000_000_000, rawSource: "/tmp/qoder.db:chat_message", pricing: [])
        try expect(mk?.model == "qmodel_x", "model_info model_key not recognized")
        // A supplied alias→friendly-name map turns the alias into the human-readable model name.
        let mapped = LocalUsageParser.parseQoderMessageRow(id: "a4", sessionId: "s1", tokenInfo: tokenInfo, modelInfo: "", gmtCreate: 1_777_000_000_000, fallbackModel: "qmodel_latest", modelAliases: ["qmodel_latest": "Qwen3.7-Max"], rawSource: "/tmp/qoder.db:chat_message", pricing: [])
        try expect(mapped?.model == "Qwen3.7-Max", "alias should map to friendly model name")
    }

    static func qoderAdapterResolvesModelFromChatRecord() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-qoder-adapter-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(atPath: url.path + "-wal")
            try? FileManager.default.removeItem(atPath: url.path + "-shm")
        }
        let db = try SQLiteTestDB(path: url.path)
        try db.exec("""
        CREATE TABLE chat_message (id TEXT PRIMARY KEY, session_id TEXT, request_id TEXT, role TEXT, token_info TEXT, model_info TEXT, gmt_create INTEGER);
        CREATE TABLE chat_record (request_id TEXT PRIMARY KEY, extra TEXT, gmt_create INTEGER);
        CREATE TABLE chat_session (session_id TEXT PRIMARY KEY, preferred_model_info TEXT, gmt_create INTEGER);
        INSERT INTO chat_message (id, session_id, request_id, role, token_info, model_info, gmt_create)
        VALUES ('m1','s1','r1','assistant','{"prompt_tokens":40502,"completion_tokens":328,"cached_tokens":36323}','', 1779493000000);
        INSERT INTO chat_record (request_id, extra, gmt_create)
        VALUES ('r1','{"modelConfig":{"key":"qmodel_latest"}}', 1779493000000);
        INSERT INTO chat_session (session_id, preferred_model_info, gmt_create)
        VALUES ('s1','{"preferred_model":"qmodel_session"}', 1779493000000);
        """)
        // Inject the alias→friendly-name map (instead of probing the installed Qoder.app) so the
        // test is deterministic: it covers resolving the alias from chat_record AND mapping it.
        let adapter = QoderSQLiteUsageAdapter(modelAliasOverride: ["qmodel_latest": "Qwen3.7-Max"])
        let source = UsageSource(tool: .qoder, name: "Qoder Test", accountId: "s1", apiKeyIdentity: "id", localLogPath: url.path)
        let records = try await adapter.refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(records.count == 1, "qoder adapter did not read chat_message")
        try expect(records[0].model == "Qwen3.7-Max", "qoder adapter did not resolve+map model (chat_record alias → friendly name)")
        try expect(records[0].inputTokens == 4179, "qoder adapter input mismatch")
        try expect(records[0].cacheTokens == 36323, "qoder adapter cache mismatch")
        try expect(records[0].totalTokens == 40830, "qoder adapter total mismatch")
        try expect(records[0].source == .qoder, "qoder adapter source mismatch")
    }

    static func qoderModelCatalogExtractsAliases() throws {
        // Mirrors the real NLS shape in Qoder's workbench bundle: modelSelector.item.<alias>":"<name>"
        // with .description siblings that must be ignored.
        let sample = #"x,"modelSelector.item.qmodel_latest":"Qwen3.7-Max","modelSelector.item.qmodel_latest.description":"desc","modelSelector.item.gm51model":"GLM-5.2","modelSelector.item.kmodel":"Kimi-K2.7-Code",y"#
        let map = QoderModelCatalog.aliases(in: sample)
        try expect(map["qmodel_latest"] == "Qwen3.7-Max", "catalog qmodel_latest mismatch")
        try expect(map["gm51model"] == "GLM-5.2", "catalog gm51model mismatch")
        try expect(map["kmodel"] == "Kimi-K2.7-Code", "catalog kmodel mismatch")
        try expect(map["qmodel_latest.description"] == nil, "catalog must not capture .description keys")
    }

    static func qoderChinaEditionKeepsItsKeys() throws {
        // Qoder CN is an edition of Qoder now. Its records are Qoder's, but keep the keys they had as
        // the QoderCN tool, so the rows stored before the merge are the same records, not new ones.
        let tokenInfo = """
        {"input_tokens":120,"output_tokens":48,"cached_input_tokens":30}
        """
        let record = LocalUsageParser.parseQoderMessageRow(edition: .china, id: "cn1", sessionId: "s1", tokenInfo: tokenInfo, modelInfo: nil, gmtCreate: 1_777_000_000_000, rawSource: "/tmp/QoderCN/local.db:chat_message", pricing: [])
        try expect(record?.source == .qoder, "a Qoder CN record is a Qoder record")
        try expect(record?.dedupeKey == "QoderCN::request::cn1", "a Qoder CN record keeps its key")
        try expect(record?.apiKeyHash == "local-qodercn", "the edition is still told apart")
        try expect(record?.model == "qoder" && record?.inputTokens == 90 && record?.cacheTokens == 30 && record?.totalTokens == 168, "tokens are read as before")
        let international = LocalUsageParser.parseQoderMessageRow(id: "i1", sessionId: "s1", tokenInfo: tokenInfo, modelInfo: nil, gmtCreate: 1_777_000_000_000, rawSource: "/tmp/Qoder/local.db:chat_message", pricing: [])
        try expect(international?.dedupeKey == "Qoder::request::i1" && international?.apiKeyHash == "local-qoder", "the international edition is keyed as before")
        try expect(QoderEdition.of(path: QoderEdition.china.defaultPath) == .china && QoderEdition.of(path: QoderEdition.international.defaultPath) == .international, "a database's edition comes from its folder")
        try expect(ToolKind(rawValue: "QoderCN") == .qoder && ToolKind(rawValue: "Qoder") == .qoder && ToolKind(rawValue: "Nope") == nil, "the old tool name reads as Qoder")
        try expect(!ToolKind.allCases.map(\.rawValue).contains("QoderCN"), "Qoder CN is no tool of its own")
        let decoded = try JSONDecoder().decode([ToolKind].self, from: Data(#"["QoderCN","KimiCode"]"#.utf8))
        try expect(decoded == [.qoder, .kimiCode], "a stored QoderCN decodes as Qoder")
    }

    static func qoderAdapterReadsBothEditions() async throws {
        let dir = try makeTempDirectory("qoder-editions")
        defer { try? FileManager.default.removeItem(at: dir) }
        func database(_ folder: String, id: String) throws -> String {
            let folderURL = dir.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            let path = folderURL.appendingPathComponent("local.db").path
            let db = try SQLiteTestDB(path: path)
            try db.exec("""
            CREATE TABLE chat_message (id TEXT PRIMARY KEY, session_id TEXT, request_id TEXT, role TEXT, token_info TEXT, model_info TEXT, gmt_create INTEGER);
            INSERT INTO chat_message VALUES ('\(id)', 's1', 'r1', 'assistant', '{"prompt_tokens":100,"completion_tokens":10,"cached_tokens":40}', '{"model_key":"qmodel_latest"}', 1779493000000);
            """)
            return path
        }
        let international = try database("Qoder", id: "m-intl")
        let china = try database("QoderCN", id: "m-cn")
        let adapter = QoderSQLiteUsageAdapter(defaultPaths: [international, china], modelAliasOverride: ["qmodel_latest": "Qwen3.7-Max"])
        let records = try await adapter.refresh(source: UsageSource(tool: .qoder, name: "Qoder", accountId: "a", apiKeyIdentity: "k"), pricing: [], cursorStore: nil, fullScan: true)
        try expect(Set(records.map(\.dedupeKey)) == ["Qoder::request::m-intl", "QoderCN::request::m-cn"], "both editions are read, each keyed as before, got \(records.map(\.dedupeKey))")
        try expect(records.allSatisfy { $0.source == .qoder && $0.model == "Qwen3.7-Max" && $0.inputTokens == 60 }, "both are Qoder records")
        try expect(Set(records.map(\.apiKeyHash)) == ["local-qoder", "local-qodercn"], "the editions are told apart")
        let registry = AdapterRegistry.defaultAdapters()
        try expect(registry.count == ToolKind.allCases.count && registry[.qoder] is QoderSQLiteUsageAdapter, "one Qoder adapter covers both editions")
    }

    static func qoderCNMergeRelabelsStoredDataOnce() throws {
        let dir = try makeTempDirectory("qoder-merge")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("usage.sqlite")
        let cnPath = "/Users/x/Library/Application Support/QoderCN/SharedClientCache/cache/db/local.db"
        func qoderCNRecord(_ key: String) -> UsageBackup.Record {
            UsageBackup.Record(dedupeKey: "QoderCN::request::\(key)", id: UUID().uuidString, source: "QoderCN", accountId: "s1", apiKeyHash: "local-qodercn", model: "GLM-5.1", timestamp: 1_779_000_000, inputTokens: 10, outputTokens: 5, cacheTokens: 0, cacheCreationTokens: 0, estimatedCost: 0.1, requestId: key, rawSource: "\(cnPath):chat_message")
        }
        do {
            // A database the previous version wrote: Qoder CN was the tool "QoderCN".
            let old = PersistentUsageRepository(dbURL: dbURL)
            _ = try old.importBackupRecords([qoderCNRecord("own")])
            try old.mirrorRecords([qoderCNRecord("mirrored")], device: "other-mac", adopting: [], deleting: [])
            try old.restoreSettings(pricing: [
                UsageBackup.Pricing(tool: "QoderCN", model: "qoder", inputPerMillion: 9, outputPerMillion: 9, cachePerMillion: 9),
                UsageBackup.Pricing(tool: "QoderCN", model: "GLM-5.1", inputPerMillion: 1, outputPerMillion: 2, cachePerMillion: 0.1),
                UsageBackup.Pricing(tool: "Qoder", model: "qoder", inputPerMillion: 1, outputPerMillion: 3, cachePerMillion: 0.1)
            ], budgets: [])
            let db = try SQLiteTestDB(path: dbURL.path)
            try db.exec("INSERT INTO refresh_cursors (source, raw_source, position, model, updated_at) VALUES ('QoderCN', '\(cnPath)', 1779000000, NULL, 0);")
            try db.exec("UPDATE usage_records SET source = 'QoderCN' WHERE dedupe_key = 'QoderCN::request::own';")
        }
        let migrated = PersistentUsageRepository(dbURL: dbURL)
        let stored = try migrated.exportBackup()
        try expect(stored.records.first { $0.dedupeKey == "QoderCN::request::own" }?.source == "Qoder", "this Mac's Qoder CN record is relabeled, keeping its key")
        try expect(stored.records.first { $0.dedupeKey == "QoderCN::request::mirrored" }?.source == "QoderCN", "a record mirrored from another Mac is left to that Mac")
        try expect(migrated.all().filter { $0.source == .qoder }.count == 2, "both read as Qoder")
        let prices = migrated.loadPricing()
        try expect(prices.filter { $0.tool == .qoder }.map(\.model) == ["GLM-5.1", "qoder"], "the pricing rows are merged, got \(prices.map(\.id))")
        try expect(prices.first { $0.model == "qoder" }?.inputPerMillion == 1, "Qoder's own row wins over the old Qoder CN one")
        try expect(stored.pricing.allSatisfy { $0.tool != "QoderCN" }, "no pricing row is left under the old name")
        try expect(migrated.refreshCursor(source: .qoder, rawSource: cnPath) == 1_779_000_000, "the Qoder CN database keeps its cursor")
        let snapshots = SafetyBackups.list(for: migrated)
        try expect(snapshots.count == 1 && snapshots[0].lastPathComponent.contains("before-qoder-merge"), "the merge snapshots the database first")
        _ = PersistentUsageRepository(dbURL: dbURL)
        try expect(SafetyBackups.list(for: migrated).count == 1, "re-opening a migrated database changes nothing")
        // A backup made before the merge imports as Qoder, keeping its keys.
        let preview = BackupImportPreview(backup: UsageBackup(exportedAt: Date(), appVersion: nil, records: [qoderCNRecord("backup")], pricing: [], budgets: []), existingKeys: [])
        try expect(preview.backup.records.first?.source == "Qoder" && preview.backup.records.first?.dedupeKey == "QoderCN::request::backup" && preview.unsupportedToolRecordCount == 0, "an old backup's Qoder CN records import as Qoder")
    }

    static func qoderParserReadsNestedUsageAndBareModel() throws {
        // Usage nested under "usage", prompt/completion naming, nested cache read/write, and a bare
        // (non-JSON) model string in model_info.
        let tokenInfo = """
        {"usage":{"prompt_tokens":200,"completion_tokens":90,"cache":{"read":50,"write":12}}}
        """
        let record = LocalUsageParser.parseQoderMessageRow(id: "m2", sessionId: "s2", tokenInfo: tokenInfo, modelInfo: "qwen3-coder", gmtCreate: 1_777_000_001, rawSource: "/tmp/qoder.db:chat_message", pricing: [])
        try expect(record?.source == .qoder, "qoder nested source mismatch")
        try expect(record?.apiKeyHash == "local-qoder", "qoder nested provider fallback mismatch")
        try expect(record?.model == "qwen3-coder", "qoder bare-string model mismatch")
        try expect(record?.inputTokens == 200, "qoder nested input mismatch")
        try expect(record?.outputTokens == 90, "qoder nested output mismatch")
        try expect(record?.cacheTokens == 62, "qoder nested cache mismatch")
        try expect(record?.cacheCreationTokens == 12, "qoder nested cache write mismatch")
        try expect(record?.cacheReadTokens == 50, "qoder nested cache read mismatch")
        try expect(record?.totalTokens == 352, "qoder nested total mismatch")
    }

    static func persistentRepositoryKeepsHistoricalRecords() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-test-\(UUID().uuidString).sqlite")
        let repository = PersistentUsageRepository(dbURL: url)
        let record = UsageRecord(source: .hermes, accountId: "deleted-account", apiKeyHash: "deleted-key", model: "m", timestamp: Date(), inputTokens: 1, outputTokens: 2, cacheTokens: 3, requestId: "persist", rawSource: "test")
        repository.upsert([record])
        let reloaded = PersistentUsageRepository(dbURL: url)
        let all = reloaded.all()
        try expect(all.count == 1, "persistent repository did not reload")
        try expect(all[0].accountId == "deleted-account", "historical account not retained")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(atPath: url.path + "-wal")
        try? FileManager.default.removeItem(atPath: url.path + "-shm")
    }

    static func pricingPersistsInSQLite() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-pricing-test-\(UUID().uuidString).sqlite")
        let repository = PersistentUsageRepository(dbURL: url)
        let item = ModelPricing(tool: .codeX, model: "custom-codex-model", inputPerMillion: 1.25, outputPerMillion: 6.5, cachePerMillion: 0.25)
        repository.upsertPricing(item)
        let reloaded = PersistentUsageRepository(dbURL: url)
        let pricing = reloaded.loadPricing()
        try expect(pricing.count == 1, "pricing was not persisted")
        try expect(pricing[0].tool == .codeX, "pricing tool mismatch")
        try expect(pricing[0].model == "custom-codex-model", "pricing model mismatch")
        try expect(abs(NSDecimalNumber(decimal: pricing[0].outputPerMillion).doubleValue - 6.5) < 0.0001, "pricing value mismatch")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(atPath: url.path + "-wal")
        try? FileManager.default.removeItem(atPath: url.path + "-shm")
    }

    static func pricingCanBeDeleted() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-pricing-delete-test-\(UUID().uuidString).sqlite")
        let keep = ModelPricing(tool: .hermes, model: "keep-model", inputPerMillion: 1, outputPerMillion: 2, cachePerMillion: 0.1)
        let drop = ModelPricing(tool: .codeX, model: "drop-model", inputPerMillion: 3, outputPerMillion: 4, cachePerMillion: 0.2)
        let repository = PersistentUsageRepository(dbURL: url)
        repository.savePricing([keep, drop])

        // Repository-level delete removes only the targeted (tool, model) row and persists.
        repository.deletePricing(drop)
        let reloaded = PersistentUsageRepository(dbURL: url).loadPricing()
        try expect(reloaded.count == 1, "delete should leave exactly one row")
        try expect(reloaded[0].id == keep.id, "delete removed the wrong row")

        // Store-level delete removes the item from the in-memory published list.
        let store = UsageStore(repository: PersistentUsageRepository(dbURL: url))
        store.setPricing(drop)
        try expect(store.pricing.contains { $0.id == drop.id }, "setup: drop should be present before deletion")
        store.deletePricing(drop)
        try expect(!store.pricing.contains { $0.id == drop.id }, "store.deletePricing did not remove the item")
        try expect(store.pricing.contains { $0.id == keep.id }, "store.deletePricing removed an unrelated item")

        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(atPath: url.path + "-wal")
        try? FileManager.default.removeItem(atPath: url.path + "-shm")
    }

    static func budgetsPersistInSQLite() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-budget-test-\(UUID().uuidString).sqlite")
        let repository = PersistentUsageRepository(dbURL: url)
        let budgets = [
            BudgetRule(period: .daily, tokenLimit: 123, costLimit: 4.5),
            BudgetRule(period: .weekly, tokenLimit: 456, costLimit: 78.9),
            BudgetRule(period: .monthly, tokenLimit: 789, costLimit: 123.45)
        ]
        repository.saveBudgets(budgets)
        let reloaded = PersistentUsageRepository(dbURL: url)
        let loaded = UsageStore.orderedBudgets(reloaded.loadBudgets())
        try expect(loaded.count == 3, "budgets were not persisted")
        try expect(loaded[0].period == .daily && loaded[0].tokenLimit == 123, "daily budget mismatch")
        try expect(abs(NSDecimalNumber(decimal: loaded[1].costLimit).doubleValue - 78.9) < 0.0001, "weekly budget cost mismatch")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(atPath: url.path + "-wal")
        try? FileManager.default.removeItem(atPath: url.path + "-shm")
    }

    static func dashboardSnapshotFiltersBySearchAndToolWithStableBaseAggregates() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-snapshot-filter-test-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(atPath: url.path + "-wal")
            try? FileManager.default.removeItem(atPath: url.path + "-shm")
        }
        let repository = PersistentUsageRepository(dbURL: url)
        let now = Date()
        repository.upsert([
            UsageRecord(source: .hermes, accountId: "alpha", apiKeyHash: "k1", model: "gpt-5.5", timestamp: now, inputTokens: 10, outputTokens: 20, cacheTokens: 5, estimatedCost: 1, rawSource: "r1"),
            UsageRecord(source: .codeX, accountId: "beta", apiKeyHash: "k2", model: "gpt-5-mini", timestamp: now.addingTimeInterval(-1), inputTokens: 100, outputTokens: 200, cacheTokens: 50, estimatedCost: 2, rawSource: "r2"),
            UsageRecord(source: .hermes, accountId: "alpha", apiKeyHash: "k3", model: "claude", timestamp: now.addingTimeInterval(-2), inputTokens: 1, outputTokens: 2, cacheTokens: 3, estimatedCost: 0.5, rawSource: "r3")
        ])
        let store = UsageStore(repository: repository)

        // Base, filter-independent aggregates cover every record (35 + 350 + 6 = 391).
        try expect(store.dashboardSnapshot.today.totalTokens == 391, "snapshot today base mismatch")
        try expect(store.dashboardSnapshot.all.totalTokens == 391, "snapshot all base mismatch")
        // Default range is today, no filters → selected equals the base.
        try expect(store.dashboardSnapshot.selected.totalTokens == 391, "snapshot selected (no filter) mismatch")
        try expect(store.dashboardSnapshot.recentRecords.count == 3, "snapshot recent count mismatch")

        // Search by account substring → only the two "alpha" hermes rows (35 + 6 = 41).
        // Filter changes rebuild the snapshot off the main thread; tests force it synchronously.
        store.searchText = "alpha"
        store.rebuildDashboardSnapshot()
        try expect(store.dashboardSnapshot.selected.totalTokens == 41, "search-by-account selected mismatch")
        try expect(store.dashboardSnapshot.toolGroups.count == 1, "search-by-account toolGroups should only contain hermes")
        try expect(store.dashboardSnapshot.toolGroups[.hermes]?.totalTokens == 41, "search-by-account hermes group mismatch")
        // Base aggregates must remain correct while filters change.
        try expect(store.dashboardSnapshot.today.totalTokens == 391, "base today changed under search filter")

        // Search by model substring → only the codeX row (350).
        store.searchText = "gpt-5-mini"
        store.rebuildDashboardSnapshot()
        try expect(store.dashboardSnapshot.selected.totalTokens == 350, "search-by-model selected mismatch")
        try expect(store.dashboardSnapshot.toolGroups[.codeX]?.totalTokens == 350, "search-by-model codeX group mismatch")

        // Tool filter (no search) → only codeX (350).
        store.searchText = ""
        store.selectedTool = .codeX
        store.rebuildDashboardSnapshot()
        try expect(store.dashboardSnapshot.selected.totalTokens == 350, "tool-filter selected mismatch")
        try expect(store.dashboardSnapshot.recentRecords.count == 1, "tool-filter recent count mismatch")

        // Clearing filters and widening the range restores the full set.
        store.selectedTool = nil
        store.selectedRange = .all
        store.rebuildDashboardSnapshot()
        try expect(store.dashboardSnapshot.selected.totalTokens == 391, "cleared-filter selected mismatch")
        try expect(store.dashboardSnapshot.recentRecords.count == 3, "cleared-filter recent count mismatch")
        try expect(store.dashboardSnapshot.all.totalTokens == 391, "base all changed across filter changes")
    }

    static func budgetProgressCanUseTokenOrCostMode() throws {
        let usage = AggregatedUsage(inputTokens: 30, outputTokens: 20, cacheTokens: 0, totalTokens: 50, estimatedCost: 80)
        let rule = BudgetRule(period: .daily, tokenLimit: 100, costLimit: 200)
        try expect(abs(BudgetEngine.progress(usage: usage, rule: rule, mode: .tokens) - 0.5) < 0.0001, "token budget progress mismatch")
        try expect(abs(BudgetEngine.progress(usage: usage, rule: rule, mode: .cost) - 0.4) < 0.0001, "cost budget progress mismatch")
    }

    static func refreshIntervalProvidesOrderedCadences() throws {
        // Cadences are declared longest first, so the pickers list them in that order. rawValues are
        // stable preference keys (persisted to UserDefaults) and must round-trip. Auto-refresh offers
        // 1h → real-time; WebDAV sync offers 24h → 5m.
        try expect(RefreshInterval.allCases.count == 13, "expected 13 intervals")
        try expect(RefreshInterval.allCases.first == .twentyFourHours && RefreshInterval.allCases.last == .realtime, "declared 24h → real-time")
        try expect(RefreshInterval.allCases.map(\.seconds) == RefreshInterval.allCases.map(\.seconds).sorted(by: >), "declared longest first")
        try expect(RefreshInterval.autoRefreshIntervals.count == 9 && RefreshInterval.autoRefreshIntervals.first == .oneHour && RefreshInterval.autoRefreshIntervals.last == .realtime, "auto-refresh offers 1h → real-time")
        try expect(WebDAVSyncSettings.intervals == [.twentyFourHours, .twelveHours, .fiveHours, .threeHours, .oneHour, .thirtyMinutes, .tenMinutes, .fiveMinutes], "sync offers 24h → 5m")
        try expect(RefreshInterval.threeHours.seconds == 10_800 && RefreshInterval.fiveHours.seconds == 18_000 && RefreshInterval.twelveHours.seconds == 43_200 && RefreshInterval.twentyFourHours.seconds == 86_400, "hour cadences mismatch")
        try expect(RefreshInterval.oneHour.seconds == 3600, "1h cadence mismatch")
        try expect(RefreshInterval.oneMinute.seconds == 60, "1m cadence mismatch")
        try expect(RefreshInterval.fiveSeconds.seconds == 5, "5s cadence mismatch")
        try expect(RefreshInterval.realtime.seconds > 0, "real-time cadence must be positive")
        try expect(RefreshInterval(rawValue: "30m") == .thirtyMinutes && RefreshInterval(rawValue: "12h") == .twelveHours, "rawValue round-trip mismatch")
        try expect(RefreshInterval.realtime.displayName(.english) == "Real-time", "english real-time label mismatch")
        try expect(RefreshInterval.realtime.displayName(.chinese) == "实时刷新", "chinese real-time label mismatch")
        try expect(RefreshInterval.twentyFourHours.displayName(.english) == "24 hours" && RefreshInterval.fiveHours.displayName(.chinese) == "5 小时", "hour labels mismatch")
        var settings = WebDAVSyncSettings()
        settings.interval = .twelveHours
        let decoded = try JSONDecoder().decode(WebDAVSyncSettings.self, from: JSONEncoder().encode(settings))
        try expect(decoded.interval == .twelveHours, "a saved sync interval reads back")
    }

    static func clearLocalDataNoOpsWhileRefreshing() async throws {
        // The reentrancy gate (added when auto-refresh started calling refreshAll on a timer) must
        // stop clearLocalData from running while a refresh is in flight — otherwise a concurrent
        // refresh could re-upsert rows into the just-cleared store. With the gate held it is a
        // no-op; once released it clears.
        let dir = try makeTempDirectory("clearguard")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        repo.upsert([UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(), inputTokens: 1, outputTokens: 1, cacheTokens: 0, requestId: "guard-1", rawSource: "r")])
        let store = UsageStore(repository: repo, widgetSummaryURL: nil)
        try expect(store.records.count == 1, "setup: store should load the seeded record")
        store.isRefreshing = true
        await store.clearLocalData()
        try expect(store.records.count == 1, "clearLocalData must no-op while a refresh is in flight")
        store.isRefreshing = false
        await store.clearLocalData()
        try expect(store.records.isEmpty, "clearLocalData must clear once the gate is released")
    }

    // MARK: - DeepSeek Harness

    /// Two frames written by Node's zstd exactly as DeepSeek Harness writes them (checksum on, one
    /// frame for the header line, one per batch): `dshFixtureText()` compressed.
    static let dshCompressedFixture = "KLUv/SR1JQMAYoYWHGBt2gM4I5H1Pk2j5bBCBs5ABWwY/BUOFkHGAAaAieDc2OiJB8pVjDtH29VRzRmPv0LTNlAMBWZZEiEdGOW8CPyqr4XNX46FZBPAtKVbf9j8QKl69flRZC0JAgA+t2hbmvj9OGwotS/9ZAAodRsAduVhIVBN0wYzzHzzx68XeRiS776J4qoKk92bEJLxvVHETBvTA24AYwBIAJYcJPYwhlhD07CJhLEeh2k4nlvTS0FxnOUw8DDK4ywcRwF4PGzBURoSGtbSODCORqFQBBjWchhrLZZYYy0LiKbBsInElEdZDLlbTKUSSptObDksHkMusYflGGJPxHqYRjHwOMvxsBqW2GJIPDYRiMdDpZRSpZSVpntKmlJKpwmRMkJGCC1KP/8p/+ttYRaDoVhiDIKlUBIaDseQx+NWi7IK1oJCURhiP47GkESJOcxiaAweB4NZ2ETiMORhFlgYgiS2MAsGRcPROIYgPMwBi2mWl7bX/q4Rba8vVX20vV5repXttWKilbK9Rqeyle21QkzWZFudjMgp2VYj/CW17+5QrYe7aHfV4l5SxVXVpElV5qrMRPk8hHgMCBkhdIg02SjP/w+Pkg+h8//DK/J+NzPRYRoh1OMi4g/x9M5///tQXX/jVf8fPtNWV/p/j7fTrf/3Ks/omf/3f8r/++feA4EGqFF4zkhSUFSSQpsBUUZCZEZE+AYSoFAIEIZBEISAYTAoAZlEGLKIsCKccO8B0j4FFkkwprOsgjJ2xXvaC+DKqmBlhxRnzTNlK725oQGbjXCSDgnNmo/I1mpzQwMyG+G0HBKYNX9ja+A2bdCzSeoG61Vd0IYzenZPeL9bW/a8Dc1IF21yw6+14awsYpYrmvBA7muwKYuWiaLaU+ulhuCyTLb7iLusx8OMZFMGIwzsgHfaA+tkRfaDIOvdx2btWIs1FjpFjEWFxTJXsbxObKIQe07SYb+UYe8trKgJCwGDVSdLsF4UWO8CNuu/Wsyv0CnqKyrwlbl75bVeE5XXc5Lw+qXueq9dRV1XCKCrOllz9SK5ejeuWcPVYm+FTpFbSW0lsLXcteq1WhGVVmlm1/XPigyzSlZWcZmszHysr1GxnrvYeoGBNBg7ZldEFQhtAtNGoNoB+UAWw3IkANffBMrwFZiQu+SpHqOBDAlnTfUYDWSQuWYZkgqsEu7KCqSfmNWwW8ZAJ1+keowIA2bImq3XtCKHTQCrhF3pVoFVN1+ztbjqyibxVf6oSvT566o/PT4i+JPyIXaZA/cY/JPYJ9gOA/4Whes+AFsMsA5oovGLTImEyf/Zsn3z072JTH67pBlTvApAE2+J"

    static func dshFixtureText() -> String {
        var text = #"{"type":"session","version":4,"id":"session-fixture","createdAt":1794345576812,"isSeeded":false,"delegationDepth":0}"# + "\n"
        text += #"{"type":"request/context","seq":0,"time":1794345576900,"data":{"provider":"deepseek-account","model":"deepseek-flash"}}"# + "\n"
        for i in 1...30 {
            text += #"{"type":"assistant/message","seq":\#(i),"time":\#(1794345576812 + i * 1000),"data":{"turn":\#(i),"step":1,"message":{"role":"assistant","content":[{"type":"text","text":"done \#(i)"}],"source":{"kind":"model","provider":"deepseek-account","model":"deepseek-flash"},"id":"m-\#(i)"},"usage":{"inputTokens":\#(i * 37),"outputTokens":\#(i * 11),"cacheReadTokens":\#(i * 512)}},"surfaceOp":"append"}"# + "\n"
        }
        return text
    }

    /// A valid zstd frame holding `text` uncompressed (raw blocks, no checksum) — enough to build
    /// DeepSeek Harness logs in tests without a zstd encoder.
    static func storedZstdFrame(_ text: String) -> [UInt8] {
        let content = Array(text.utf8)
        var frame: [UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x50] // magic, descriptor, 1 MiB window
        var offset = 0
        repeat {
            let size = min(128 * 1024, content.count - offset)
            let last = offset + size == content.count
            let header = size << 3 | (last ? 1 : 0)
            frame += [UInt8(header & 0xFF), UInt8(header >> 8 & 0xFF), UInt8(header >> 16 & 0xFF)]
            frame += content[offset..<(offset + size)]
            offset += size
        } while offset < content.count
        return frame
    }

    static func dshHeader(_ id: String, seeded: Bool = false) -> String {
        #"{"type":"session","version":4,"id":"\#(id)","createdAt":1794400000000,"isSeeded":\#(seeded),"delegationDepth":0}"# + "\n"
    }

    static func dshContext(seq: Int, provider: String = "deepseek-account", model: String = "deepseek-flash") -> String {
        #"{"type":"request/context","seq":\#(seq),"time":1794400000001,"data":{"provider":"\#(provider)","model":"\#(model)"}}"# + "\n"
    }

    static func dshMessage(seq: Int, id: String, input: Int, output: Int = 10, cacheRead: Int = 0, model: String = "deepseek-flash") -> String {
        #"{"type":"assistant/message","seq":\#(seq),"time":\#(1794400010000 + seq * 1000),"data":{"turn":\#(seq),"step":1,"message":{"role":"assistant","content":[{"type":"text","text":"ok"}],"source":{"kind":"model","provider":"deepseek-account","model":"\#(model)"},"id":"\#(id)"},"usage":{"inputTokens":\#(input),"outputTokens":\#(output),"cacheReadTokens":\#(cacheRead)}},"surfaceOp":"append"}"# + "\n"
    }

    static func dshEndSeed(seq: Int, inherited: Bool) -> String {
        #"{"type":"session/end-seed","seq":\#(seq),"time":1794400005000,"data":{\#(inherited ? #""inherited":true"# : "")}}"# + "\n"
    }

    static func zstdDecodesDeepSeekHarnessFramesAndRejectsDamage() throws {
        guard let data = Data(base64Encoded: dshCompressedFixture) else { throw TestFailure("bad fixture") }
        let fixture = [UInt8](data)
        let decoded = try Zstd.decompress(fixture)
        try expect(String(decoding: decoded, as: UTF8.self) == dshFixtureText(), "the Node-written frames must decode to the original JSONL")
        let header = try Zstd.decodeFrame(fixture, at: 0)
        try expect(header.end == 113 && String(decoding: header.content ?? [], as: UTF8.self).hasPrefix(#"{"type":"session""#), "the first frame holds only the header line")
        let body = try Zstd.decodeFrame(fixture, at: 113)
        try expect(body.end == fixture.count, "the second frame ends the file")
        // A frame still being written (any strict prefix) is truncated — never corrupt, never decoded.
        for cut in 114..<fixture.count {
            do {
                _ = try Zstd.decodeFrame(Array(fixture[..<cut]), at: 113)
                throw TestFailure("a prefix ending at \(cut) decoded")
            } catch Zstd.DecodeError.truncated {
            }
        }
        // A flipped checksum byte is corruption.
        var damaged = fixture
        damaged[damaged.count - 1] ^= 0xFF
        do {
            _ = try Zstd.decodeFrame(damaged, at: 113)
            throw TestFailure("a bad checksum was accepted")
        } catch Zstd.DecodeError.corrupt {
        }
        // Raw-block frames, including one spanning several 128 KiB blocks.
        let big = String(repeating: "0123456789abcdef", count: 20_000)
        let stored = try Zstd.decompress(storedZstdFrame(big) + storedZstdFrame(""))
        try expect(stored == Array(big.utf8), "stored frames must round-trip")
    }

    static func deepSeekHarnessParserCountsMessagesAttemptsAndCompaction() throws {
        var state = DeepSeekHarnessParseState()
        func parse(_ line: String) -> UsageRecord? {
            DeepSeekHarnessUsageAdapter.parseEvent(line, sessionId: "session-x", state: &state, pricing: UsageStore.defaultPricing(), rawSource: "/tmp/dsh/session.v4.jsonl.zstd")
        }
        try expect(parse(#"{"type":"request/context","seq":3,"time":1794400000001,"data":{"provider":"deepseek-account","model":"deepseek-flash","contextWindow":1048576}}"#) == nil, "request/context carries no usage")
        try expect(state.provider == "deepseek-account" && state.model == "deepseek-flash", "request/context sets the route")

        // A successful attempt: inputTokens is already uncached; the stream's usage chunk repeats data.usage.
        let message = parse(#"{"type":"assistant/message","seq":4,"time":1794400012345,"data":{"turn":1,"step":1,"message":{"role":"assistant","content":[],"source":{"kind":"model","provider":"deepseek-account","model":"deepseek-v4-pro"},"id":"0b6f3c1e"},"usage":{"inputTokens":1834,"outputTokens":412,"cacheReadTokens":15360,"cacheWriteTokens":0,"totalTokens":17606},"stream":[{"type":"chunk","time":1794400012340,"chunk":{"type":"usage","usage":{"inputTokens":1834,"outputTokens":412,"cacheReadTokens":15360,"cacheWriteTokens":0,"totalTokens":17606}}}]},"surfaceOp":"append"}"#)
        try expect(message?.source == .deepSeekHarness && message?.model == "deepseek-v4-pro" && message?.apiKeyHash == "deepseek-account", "the message's own route wins")
        try expect(message?.inputTokens == 1834 && message?.outputTokens == 412 && message?.cacheTokens == 15360 && message?.cacheCreationTokens == 0 && message?.totalTokens == 17606, "message tokens wrong: \(String(describing: message))")
        try expect(message?.requestId == "message:0b6f3c1e" && message?.accountId == "session-x", "keyed by the message id")
        try expect(message?.timestamp == Date(timeIntervalSince1970: 1_794_400_012.345), "timestamp is the event's ms time")
        // 1834 × 1.32 + 412 × 3.96 + 15360 × 0.044 per million.
        try expect(abs(NSDecimalNumber(decimal: message?.estimatedCost ?? 0).doubleValue - 0.00472824) < 1e-12, "cost uses the deepseek-v4-pro default price, got \(String(describing: message?.estimatedCost))")

        // Usage only in the stream: the LAST usage chunk counts (they are cumulative), not their sum.
        let streamed = parse(#"{"type":"assistant/message","seq":5,"time":1794400013000,"data":{"turn":2,"step":1,"message":{"role":"assistant","content":[],"source":{"kind":"model","provider":"deepseek-account","model":"deepseek-flash"},"id":"m2"},"stream":[{"type":"chunk","time":1,"chunk":{"type":"usage","usage":{"inputTokens":5,"outputTokens":1}}},{"type":"chunk","time":2,"chunk":{"type":"usage","usage":{"inputTokens":100,"outputTokens":20,"cacheReadTokens":64}}},{"type":"chunk","time":3,"chunk":{"type":"finish","reason":{"kind":"stop"}}}]}}"#)
        try expect(streamed?.inputTokens == 100 && streamed?.outputTokens == 20 && streamed?.cacheReadTokens == 64, "only the last usage chunk counts")

        // A failed attempt with zero usage (a 429) is noise; one with usage is a billed request whose
        // model comes from the route.
        try expect(parse(#"{"type":"assistant/attempt","seq":6,"time":1794400014000,"data":{"turn":3,"step":1,"stream":[{"type":"chunk","time":1,"chunk":{"type":"usage","usage":{"inputTokens":0,"outputTokens":0,"totalTokens":0}}}]}}"#) == nil, "a zero-usage attempt is skipped")
        let attempt = parse(#"{"type":"assistant/attempt","seq":7,"time":1794400015000,"data":{"turn":3,"step":1,"stream":[{"type":"chunk","time":1,"chunk":{"type":"usage","usage":{"inputTokens":500,"outputTokens":7}}},{"type":"chunk","time":2,"chunk":{"type":"finish","reason":{"kind":"error"}}}]}}"#)
        try expect(attempt?.model == "deepseek-flash" && attempt?.apiKeyHash == "deepseek-account" && attempt?.inputTokens == 500, "an attempt takes the route's model")
        try expect(attempt?.requestId == "attempt:3:1:1794400015000:500:7:0:0", "attempts are keyed by turn, step, time and counts, got \(String(describing: attempt?.requestId))")

        let compaction = parse(#"{"type":"compaction/summary","seq":8,"time":1794400016000,"data":{"compactionId":"c-1","summary":[],"llmStreamCall":true,"provider":"deepseek-account","model":"deepseek-flash","usage":{"inputTokens":3100,"outputTokens":900,"cacheReadTokens":48000,"cacheWriteTokens":0}}}"#)
        try expect(compaction?.requestId == "compaction:c-1" && compaction?.inputTokens == 3100 && compaction?.cacheTokens == 48000, "compaction calls are counted")

        try expect(parse(#"{"type":"tool/result","seq":9,"time":1,"data":{"usage":{"inputTokens":1}}}"#) == nil, "other events are skipped")
        state.ownFromSeq = 20
        try expect(parse(dshMessage(seq: 19, id: "inherited", input: 9)) == nil, "a fork's inherited events are skipped")
        try expect(parse(dshMessage(seq: 20, id: "own", input: 9))?.requestId == "message:own", "the fork's own events count")
        // Out-of-range numbers (a misbehaving gateway) are ignored instead of trapping.
        try expect(parse(#"{"type":"assistant/message","seq":30,"time":1e19,"data":{"turn":1e19,"step":1,"message":{"id":"huge"},"usage":{"inputTokens":1e19,"outputTokens":9223372036854775807,"cacheReadTokens":-5}}}"#) == nil, "out-of-range counts read as 0")
        try expect(parse(#"{"type":"assistant/message","seq":31,"time":1e19,"data":{"turn":1,"step":1,"message":{"id":"huge-time"},"usage":{"inputTokens":5}}}"#)?.inputTokens == 5, "an out-of-range time doesn't trap")
    }

    static func deepSeekHarnessAdapterReadsNewestGenerationAndSkipsForkPrefix() async throws {
        let dir = try makeTempDirectory("dsh-discovery")
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = dir.appendingPathComponent("--proj--")
        func write(_ session: String, _ file: String, _ bytes: [UInt8]) throws {
            let folder = project.appendingPathComponent(session)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(bytes).write(to: folder.appendingPathComponent(file))
        }
        // An older generation stays next to the migrated one: only v4 is read.
        try write("session-a", "session.v3.jsonl.zstd", storedZstdFrame(dshHeader("session-a")) + storedZstdFrame(dshMessage(seq: 5, id: "a", input: 100)))
        try write("session-a", "session.v4.jsonl.zstd", storedZstdFrame(dshHeader("session-a")) + storedZstdFrame(dshContext(seq: 0) + dshMessage(seq: 6, id: "a", input: 100) + dshMessage(seq: 7, id: "b", input: 200)))
        try write("session-a", "session.lock", [])
        try write("session-a", "session.v4.jsonl.zstd.0123456789ab.tmp", Array("garbage".utf8))
        // A fork of a fork: everything before the LAST inherited marker is copied from ancestors.
        try write("session-b", "session.v4.jsonl.zstd", storedZstdFrame(dshHeader("session-b", seeded: true)) + storedZstdFrame(
            dshContext(seq: 0) + dshMessage(seq: 1, id: "grandparent", input: 1) + dshEndSeed(seq: 2, inherited: true)
            + dshMessage(seq: 3, id: "a", input: 100) + dshEndSeed(seq: 4, inherited: true) + dshEndSeed(seq: 5, inherited: false)
            + dshMessage(seq: 6, id: "c", input: 300)))
        // Uncompressed logs (compression: 'none').
        try write("session-c", "session.v4.jsonl", Array((dshHeader("session-c") + dshMessage(seq: 1, id: "d", input: 400)).utf8))
        // A pre-release v1 log is not parsed.
        try write("session-d", "session.v1.jsonl.zstd", storedZstdFrame(dshHeader("session-d")) + storedZstdFrame(dshMessage(seq: 1, id: "e", input: 500)))
        // A complete frame that fails its checksum: DeepSeek Harness rejects such a log, and reading
        // stops there rather than skipping ahead.
        guard let fixture = Data(base64Encoded: dshCompressedFixture) else { throw TestFailure("bad fixture") }
        var damagedFrame = [UInt8](fixture)[113...]
        damagedFrame[damagedFrame.endIndex - 1] ^= 0xFF
        try write("session-e", "session.v4.jsonl.zstd", storedZstdFrame(dshHeader("session-e")) + damagedFrame + storedZstdFrame(dshMessage(seq: 40, id: "after-damage", input: 1)))

        try expect(DeepSeekHarnessUsageAdapter.generation(ofFileName: "session.jsonl")?.generation == 0, "session.jsonl is v0")
        try expect(DeepSeekHarnessUsageAdapter.generation(ofFileName: "session.v12.jsonl.zstd").map { [$0.generation, $0.compressed ? 1 : 0] } == [12, 1], "session.v12.jsonl.zstd is v12, compressed")
        for name in ["session.v0.jsonl", "session.lock", "session.v4.jsonl.zstd.0123456789ab.tmp", "session.migration.x.jsonl.zstd.tmp", "session.vx.jsonl"] {
            try expect(DeepSeekHarnessUsageAdapter.generation(ofFileName: name) == nil, "\(name) is not a log")
        }
        let logs = DeepSeekHarnessUsageAdapter.discoverLogs(roots: [dir.path])
        try expect(logs.map { ($0.path as NSString).lastPathComponent } == ["session.v4.jsonl.zstd", "session.v4.jsonl.zstd", "session.v4.jsonl", "session.v1.jsonl.zstd", "session.v4.jsonl.zstd"], "discovery picks each session's newest generation, got \(logs)")

        let adapter = DeepSeekHarnessUsageAdapter(defaultRoots: [dir.path])
        let result = try await adapter.scan(source: UsageSource(tool: .deepSeekHarness, name: "t", accountId: "a", apiKeyIdentity: "i"), pricing: [], cursorStore: nil, fullScan: true)
        try expect(result.records.compactMap(\.requestId).sorted() == ["message:a", "message:b", "message:c", "message:d"], "got \(result.records.compactMap(\.requestId))")
        try expect(result.records.first { $0.requestId == "message:c" }?.accountId == "session-b", "a fork's own usage is attributed to the fork")
        try expect(result.records.first { $0.requestId == "message:a" }?.rawSource.hasSuffix("session-a/session.v4.jsonl.zstd") == true, "the v3 generation is never read")
        try expect(result.fullyReadFiles.count == 3 && result.fullyReadFiles.keys.allSatisfy { !$0.contains("session-e") }, "the three undamaged logs were read in full")
    }

    static func deepSeekHarnessAdapterResumesAtFrameBoundaries() async throws {
        let dir = try makeTempDirectory("dsh-incremental")
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("sessions/--p--/session-i")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("session.v4.jsonl.zstd")
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let adapter = DeepSeekHarnessUsageAdapter(defaultRoots: [dir.appendingPathComponent("sessions").path])
        let source = UsageSource(tool: .deepSeekHarness, name: "t", accountId: "a", apiKeyIdentity: "i")
        func append(_ bytes: [UInt8]) throws {
            let handle = try FileHandle(forWritingTo: log)
            handle.seekToEndOfFile()
            handle.write(Data(bytes))
            try handle.close()
        }
        func size() -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: log.path))?[.size] as? NSNumber)?.int64Value ?? -1 }
        func pass() async throws -> [UsageRecord] { try await adapter.scan(source: source, pricing: [], cursorStore: repo, fullScan: false).records }

        try Data(storedZstdFrame(dshHeader("session-i")) + storedZstdFrame(dshContext(seq: 0) + dshMessage(seq: 1, id: "m1", input: 10))).write(to: log)
        let first = try await pass()
        try expect(first.compactMap(\.requestId) == ["message:m1"], "first pass reads the first batch")
        try expect(repo.refreshCursor(source: .deepSeekHarness, rawSource: log.path) == Double(size()), "the cursor sits at the end of the last frame")

        // The next batch holds an attempt (no model of its own), then a frame still being written.
        let attempt = #"{"type":"assistant/attempt","seq":2,"time":1794400020000,"data":{"turn":2,"step":1,"stream":[{"type":"chunk","time":1,"chunk":{"type":"usage","usage":{"inputTokens":500,"outputTokens":0}}}]}}"# + "\n"
        let pending = storedZstdFrame(dshMessage(seq: 3, id: "m3", input: 30))
        try append(storedZstdFrame(attempt) + pending[..<(pending.count / 2)])
        let second = try await pass()
        try expect(second.compactMap(\.requestId) == ["attempt:2:1:1794400020000:500:0:0:0"], "only the complete frame is read, got \(second.compactMap(\.requestId))")
        try expect(second.first?.model == "deepseek-flash" && second.first?.apiKeyHash == "deepseek-account", "a resumed read keeps the route from before the cursor")
        try expect(repo.refreshCursor(source: .deepSeekHarness, rawSource: log.path) == Double(size() - Int64(pending.count / 2)), "the cursor stops before the partial frame")

        // DeepSeek Harness repairs a torn tail by truncating it and writing the records again.
        let handle = try FileHandle(forWritingTo: log)
        try handle.truncate(atOffset: UInt64(size() - Int64(pending.count / 2)))
        try handle.close()
        try append(pending)
        let third = try await pass()
        try expect(third.compactMap(\.requestId) == ["message:m3"], "the completed frame is read once")
        let fourth = try await pass()
        try expect(fourth.isEmpty, "nothing new, nothing read")

        // A tail too short to hold a frame magic, then junk that isn't a frame: neither looks like a
        // replaced file, so the log isn't re-emitted on every pass.
        let settled = repo.refreshCursor(source: .deepSeekHarness, rawSource: log.path)
        try append([0x28, 0xB5])
        let shortTail = try await pass()
        try expect(shortTail.isEmpty && repo.refreshCursor(source: .deepSeekHarness, rawSource: log.path) == settled, "a 2-byte tail is a frame in progress")
        try append([0, 0, 0, 0, 0, 0])
        let junk = try await pass()
        let junkAgain = try await pass()
        try expect(junk.isEmpty && junkAgain.isEmpty && repo.refreshCursor(source: .deepSeekHarness, rawSource: log.path) == settled, "a junk tail is not read as a replaced log")
        let trim = try FileHandle(forWritingTo: log)
        try trim.truncate(atOffset: UInt64(settled ?? 0))
        try trim.close()

        let full = try await adapter.scan(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(full.records.count == 3 && full.fullyReadFiles[log.path] == size(), "a full scan reads all three requests")

        // The log was replaced by one where the cursor lands inside a frame: read it from the top.
        try Data(storedZstdFrame(dshHeader("session-i")) + storedZstdFrame(dshContext(seq: 0) + dshMessage(seq: 1, id: "m1", input: 10) + dshMessage(seq: 2, id: "m5", input: 50) + dshMessage(seq: 3, id: "m6", input: 60))).write(to: log)
        let replaced = try await pass()
        try expect(replaced.compactMap(\.requestId) == ["message:m1", "message:m5", "message:m6"], "a misaligned cursor rereads the log, got \(replaced.compactMap(\.requestId))")
        // A log cut back below the cursor is read again too.
        try Data(storedZstdFrame(dshHeader("session-i")) + storedZstdFrame(dshMessage(seq: 1, id: "m1", input: 10))).write(to: log)
        let shrunk = try await pass()
        try expect(shrunk.compactMap(\.requestId) == ["message:m1"], "a shrunken log is reread, got \(shrunk.compactMap(\.requestId))")
    }

    static func deepSeekHarnessPricingIsSeededOnlyForANewlySeenTool() throws {
        let olderTools = Set(ToolKind.allCases.filter { $0 != .deepSeekHarness }.map(\.rawValue))
        let seeded = UsageStore.defaultPricingForNewlySeenTools(knownTools: olderTools)
        try expect(!seeded.isEmpty && seeded.allSatisfy { $0.tool == .deepSeekHarness }, "an upgrade seeds only the new tool's rows")
        try expect(seeded.contains { $0.model == "deepseek-flash" } && seeded.contains { $0.model == "deepseek-v4-pro" }, "the DeepSeek models are priced")
        try expect(UsageStore.defaultPricingForNewlySeenTools(knownTools: olderTools.union([ToolKind.deepSeekHarness.rawValue])).isEmpty, "a tool already seen is never re-seeded, so a deleted row stays deleted")
        let existing = UsageStore.defaultPricing().filter { $0.tool != .deepSeekHarness }
        let merged = UsageStore.pricingByAddingMissingDefaults(seeded, to: existing, from: UsageStore.defaultPricing())
        try expect(merged.contains { $0.tool == .deepSeekHarness && $0.model == "deepseek-flash" }, "the new tool's rows are added to an existing table")
        // A model the table already prices under another tool keeps that row as its price for every
        // tool: a user's custom deepseek-v4-pro row must not lose the any-tool role to a merged default.
        let custom = ModelPricing(tool: .openCode, model: "deepseek-v4-pro", inputPerMillion: 9, outputPerMillion: 27, cachePerMillion: 0.3)
        let withCustom = UsageStore.pricingByAddingMissingDefaults(seeded, to: [custom], from: UsageStore.defaultPricing())
        try expect(!withCustom.contains { $0.tool == .deepSeekHarness && $0.model == "deepseek-v4-pro" }, "a default doesn't shadow the user's price for the same model")
        let hermesRecord = UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "deepseek-v4-pro", timestamp: Date(), inputTokens: 1_000_000, outputTokens: 0, cacheTokens: 0, rawSource: "r")
        try expect(PricingEngine.estimate(record: hermesRecord, pricing: withCustom.sorted { ($0.tool.rawValue, $0.model) < ($1.tool.rawValue, $1.model) }) == 9, "after a relaunch (rows sorted by tool) the user's row still prices it")
    }

    // MARK: - Re-pricing fallback-priced records

    /// 1M input, 100K output, 2M cache tokens: $5.10 at the $3 / $15 / $0.30 fallback.
    static func pricingRecord(_ id: String, tool: ToolKind = .codeX, model: String, cost: Decimal? = nil) -> UsageRecord {
        var record = UsageRecord(source: tool, accountId: "a", apiKeyHash: "k", model: model, timestamp: Date(timeIntervalSince1970: 1_790_000_000), inputTokens: 1_000_000, outputTokens: 100_000, cacheTokens: 2_000_000, requestId: id, rawSource: "/tmp/\(id).jsonl")
        record.estimatedCost = cost ?? PricingEngine.estimate(record: record, pricing: [])
        return record
    }

    static func repricingGivesFallbackPricedRecordsTheirRealPrice() throws {
        let pricing = [
            ModelPricing(tool: .codeX, model: "priced-now", inputPerMillion: 1, outputPerMillion: 2, cachePerMillion: 0.1),
            ModelPricing(tool: .codeX, model: "row-priced", inputPerMillion: 5, outputPerMillion: 30, cachePerMillion: 0.5),
        ]
        let fallbackPriced = pricingRecord("a", model: "priced-now")
        try expect(abs(NSDecimalNumber(decimal: fallbackPriced.estimatedCost).doubleValue - 5.1) < 1e-9, "the fallback is $3 / $15 / $0.30")
        var rowPriced = pricingRecord("b", model: "row-priced")
        rowPriced.estimatedCost = PricingEngine.estimate(record: rowPriced, pricing: pricing)
        let records = [
            fallbackPriced,
            rowPriced,                                                           // priced by its row: kept
            pricingRecord("c", model: "still-unpriced"),                         // no row yet: kept
            pricingRecord("d", model: "priced-now", cost: Decimal(string: "0.77")!), // a cost the tool reported: kept
            pricingRecord("e", tool: .hermes, model: "priced-now"),              // priced by the model's row under another tool
        ]
        let repriced = UsageStore.recordsRepricedFromFallback(records, pricing: pricing)
        try expect(repriced.compactMap(\.requestId) == ["a", "e"], "only fallback-priced records whose model now has a price change, got \(repriced.compactMap(\.requestId))")
        // 1M × $1 + 100K × $2 + 2M × $0.10 per million.
        try expect(repriced.allSatisfy { abs(NSDecimalNumber(decimal: $0.estimatedCost).doubleValue - 1.4) < 1e-9 }, "they take the row's price")
        try expect(UsageStore.recordsRepricedFromFallback(repriced, pricing: pricing).isEmpty, "re-pricing is idempotent")
        try expect(UsageStore.recordsRepricedFromFallback(records, pricing: pricing, eligibleModels: ["row-priced"]).isEmpty, "models outside eligibleModels are never touched")

        // A real row at the fallback's own rates (Sonnet: $3 / $15 / $0.30) yields the same value as the
        // fallback. Once the user edits that row, its history must not be rewritten: the model already
        // had a price, so it isn't eligible.
        let sonnet = pricingRecord("s", tool: .claudeCode, model: "claude-sonnet-4-6")
        let edited = [ModelPricing(tool: .claudeCode, model: "claude-sonnet-4-6", inputPerMillion: 2, outputPerMillion: 10, cachePerMillion: 0.2)]
        try expect(UsageStore.recordsRepricedFromFallback([sonnet], pricing: edited, eligibleModels: []).isEmpty, "editing an existing row never re-prices its history")
    }

    static func storeRepricesFallbackRecordsAfterASnapshot() async throws {
        let dir = try makeTempDirectory("reprice")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        repo.upsert([pricingRecord("a", model: "priced-now"), pricingRecord("c", model: "still-unpriced")])
        let store = UsageStore(repository: repo, registry: AdapterRegistry(adapters: [:]), widgetSummaryURL: nil)
        store.setPricing(ModelPricing(tool: .codeX, model: "priced-now", inputPerMillion: 1, outputPerMillion: 2, cachePerMillion: 0.1))
        let pricedNow = await store.repriceFallbackPricedRecords(previouslyPricedModels: nil)
        try expect(pricedNow?.contains("priced-now") == true, "it reports the models priced now")
        let costs = Dictionary(uniqueKeysWithValues: repo.all().map { ($0.requestId ?? "", NSDecimalNumber(decimal: $0.estimatedCost).doubleValue) })
        try expect(abs((costs["a"] ?? 0) - 1.4) < 1e-9 && abs((costs["c"] ?? 0) - 5.1) < 1e-9, "the stored cost of the newly priced record changes, got \(costs)")
        try expect(store.records.contains { $0.requestId == "a" && abs(NSDecimalNumber(decimal: $0.estimatedCost).doubleValue - 1.4) < 1e-9 }, "the store shows the new cost")
        let snapshots = SafetyBackups.list(for: repo)
        try expect(snapshots.count == 1, "one safety snapshot is written")
        let before = PersistentUsageRepository(dbURL: snapshots[0]).all().first { $0.requestId == "a" }
        try expect(abs(NSDecimalNumber(decimal: before?.estimatedCost ?? 0).doubleValue - 5.1) < 1e-9, "the snapshot holds the cost from before the change")

        // Next launch: nothing newly priced, so nothing changes and no snapshot is taken — even after
        // the user edits the row.
        store.setPricing(ModelPricing(tool: .codeX, model: "priced-now", inputPerMillion: 7, outputPerMillion: 7, cachePerMillion: 7))
        _ = await store.repriceFallbackPricedRecords(previouslyPricedModels: pricedNow)
        let after = repo.all().first { $0.requestId == "a" }
        try expect(abs(NSDecimalNumber(decimal: after?.estimatedCost ?? 0).doubleValue - 1.4) < 1e-9 && SafetyBackups.list(for: repo).count == 1, "an edited row doesn't rewrite history or take another snapshot")
    }

    static func pricingCatalogHasOneRowPerToolAndModel() throws {
        let keys = UsageStore.defaultPricing().map { "\($0.tool.rawValue)\u{1}\($0.model.lowercased())" }
        try expect(Set(keys).count == keys.count, "every default (tool, model) pair is listed once")
        try expect(UsageStore.pricingCatalog.allSatisfy { $0.inputPerMillion > 0 && $0.outputPerMillion > 0 && $0.cachePerMillion >= 0 }, "catalog prices are positive")
        // An upgrading table missing a catalog row receives it; a row the user edited keeps its value.
        let edited = ModelPricing(tool: .claudeCode, model: "claude-opus-5-5", inputPerMillion: 1, outputPerMillion: 1, cachePerMillion: 1)
        let merged = UsageStore.pricingByAddingMissingDefaults(UsageStore.pricingCatalog.map { (tool: $0.tool, model: $0.model) }, to: [edited], from: UsageStore.defaultPricing())
        try expect(merged.count == UsageStore.pricingCatalog.count && merged.first == edited, "the merge adds the missing catalog rows and leaves the edited one")
    }

    static func pricingCatalogPricesTheModelsToolsLog() throws {
        // Models the tools have logged without a row (priced by the fallback until catalog version 3),
        // and corrected defaults: input, output and cache tokens, a million each.
        let expected: [(ToolKind, String, Double)] = [
            (.codeX, "gpt-6.3-astra", 8 + 40 + 0.4),
            (.codeX, "gpt-5.5", 5 + 30 + 0.5),
            (.openCode, "qwen4-max", 1.5 + 4.5 + 0.075),
            (.openCode, "glm-5.4", 1.4 + 4.4 + 0.26),
            (.openCode, "deepseek-v4.1-flash-1017", 0.3 + 1.2 + 0.006),
            (.claudeCode, "claude-opus-4-1-20250805", 15 + 75 + 1.5),
            (.miniMaxCode, "MiniMax-M4-Highspeed", 1.6 + 6.2 + 0.1),
            (.zCode, "GLM-5.2", 1.4 + 4.4 + 0.26),
        ]
        for (tool, model, cost) in expected {
            let record = UsageRecord(source: tool, accountId: "a", apiKeyHash: "k", model: model, timestamp: Date(), inputTokens: 1_000_000, outputTokens: 1_000_000, cacheTokens: 1_000_000, rawSource: "r")
            try expect(PricingEngine.matchingPricing(for: record, in: UsageStore.defaultPricing()) != nil, "\(model) has a default row")
            let estimate = NSDecimalNumber(decimal: PricingEngine.estimate(record: record, pricing: UsageStore.defaultPricing())).doubleValue
            try expect(abs(estimate - cost) < 1e-9, "\(model) is priced at its list price: \(estimate)")
        }
    }

    static func pricingCatalogVersionsMergeOnlyNewerRows() throws {
        // A table that received version 2 gets only the version 3 rows: a v1/v2 row the user deleted
        // stays deleted. A table that never received the catalog gets all of it.
        try expect(UsageStore.pricingCatalogRows(newerThan: 0).count == UsageStore.pricingCatalog.count, "version 0 receives the whole catalog")
        let v3 = UsageStore.pricingCatalogRows(newerThan: 2)
        try expect(v3.contains { $0.model == "gpt-6.3-astra" } && !v3.contains { $0.model == "gpt-6.2-sol" || $0.model == "claude-haiku-5-5" }, "only the rows added after version 2")
        try expect(UsageStore.pricingCatalogRows(newerThan: 1).contains { $0.model == "gpt-6.2-sol" }, "version 1 also receives version 2")
        try expect(UsageStore.pricingCatalogRows(newerThan: 3).isEmpty, "nothing after the newest version")
        let deleted = UsageStore.defaultPricing().filter { $0.model != "claude-haiku-5-5" && !v3.contains($0) }
        let merged = UsageStore.pricingByAddingMissingDefaults(v3.map { (tool: $0.tool, model: $0.model) }, to: deleted, from: UsageStore.defaultPricing())
        try expect(!merged.contains { $0.model == "claude-haiku-5-5" } && merged.count == deleted.count + v3.count, "the deleted v1 row isn't merged back")
    }

    static func supersededDefaultPricesAreUpgraded() throws {
        // Rows still at a default an earlier version seeded get the corrected default; edited rows don't.
        let old55 = ModelPricing(tool: .codeX, model: "gpt-5.5", inputPerMillion: 5, outputPerMillion: 20, cachePerMillion: 0.5)
        let oldGLM = ModelPricing(tool: .zCode, model: "GLM-5", inputPerMillion: 0.6, outputPerMillion: 2.2, cachePerMillion: 0.11)
        let edited = ModelPricing(tool: .codeX, model: "gpt-5.4", inputPerMillion: 5, outputPerMillion: 25, cachePerMillion: 0.5)
        let other = ModelPricing(tool: .codeX, model: "my-own-model", inputPerMillion: 5, outputPerMillion: 20, cachePerMillion: 0.5)
        let upgraded = UsageStore.pricingByUpgradingSupersededDefaults([old55, oldGLM, edited, other])
        try expect(upgraded.map(\.id) == [old55, oldGLM, edited, other].map(\.id), "rows keep their place")
        let defaults = Dictionary(UsageStore.defaultPricing().map { ($0.id, $0) }) { first, _ in first }
        try expect(upgraded[0] == defaults[old55.id] && upgraded[0].outputPerMillion == 30, "gpt-5.5 gets its default, 5 / 30 / 0.5")
        try expect(upgraded[1] == defaults[oldGLM.id] && upgraded[1].inputPerMillion == 1, "GLM-5 gets its default, 1 / 3.2 / 0.2")
        try expect(upgraded[2] == edited && upgraded[3] == other, "an edited row and another model's row stay as they are")
        try expect(UsageStore.pricingByUpgradingSupersededDefaults(upgraded) == upgraded, "upgrading twice changes nothing")
        try expect(UsageStore.pricingByUpgradingSupersededDefaults(UsageStore.defaultPricing()) == UsageStore.defaultPricing(), "current defaults stay")
    }

    // MARK: - Antigravity

    static func antigravityParserReadsUsageAttemptsAndModel() throws {
        let blob = agyGeneration(requestId: "traj-1-0", messageId: "resp-1", input: 10300, output: 38, thinking: 26, cacheRead: 2048, extraAttempts: [("resp-0", 500)])
        guard let generation = AntigravityUsageAdapter.parseGeneration(blob) else { throw TestFailure("a well-formed generation must parse") }
        let usage = generation.usage
        try expect(usage?.inputTokens == 10300 && usage?.outputTokens == 38 && usage?.cacheReadTokens == 2048 && usage?.cacheWriteTokens == 0 && usage?.messageId == "resp-1", "the final usage is read")
        try expect(generation.requestId == "traj-1-0" && generation.responseModel == "gemini-4-carbon" && generation.displayName == "Gemini 4 Carbon (High)", "request id and model are read")
        try expect(generation.stepIndices == [1] && generation.executionId == "exec-traj-1-0" && generation.hasChatModel, "steps and execution id are read")
        try expect(generation.retryUsages.map(\.messageId) == ["resp-0", "resp-1"], "every attempt is listed, the successful one too")
        // Thinking left out of output_tokens is added back.
        let split = pbBytes(1, pbBytes(4, pbInt(2, 100) + pbInt(3, 12) + pbInt(9, 26) + pbInt(10, 12)))
        try expect(AntigravityUsageAdapter.parseGeneration(split)?.usage?.outputTokens == 38, "output covers thinking and response")
        try expect(AntigravityUsageAdapter.parseGeneration(Array(blob.dropLast())) == nil, "a truncated blob is rejected, not misread")
        try expect(AntigravityUsageAdapter.parseGeneration([0x08]) == nil && AntigravityUsageAdapter.parseGeneration([0x0B]) == nil, "a cut varint or a group is malformed")
        try expect(AntigravityUsageAdapter.parseGeneration([])?.hasChatModel == false, "an empty row is no model call")
    }

    static func antigravityModelNamesDropTheThinkingLevel() throws {
        let name = AntigravityUsageAdapter.modelName
        try expect(name("gemini-4-carbon", nil, "Gemini 4 Carbon (High)") == "gemini-4-carbon", "the response model wins")
        try expect(name(nil, nil, "Gemini 4 Carbon (High)") == "gemini-4-carbon", "the display name is the fallback")
        try expect(name("", "models/gemini-3.8-flash", nil) == "gemini-3.8-flash", "a resource path is cut to the model")
        try expect(name("claude-opus-5-5@20261001", nil, nil) == "claude-opus-5-5", "a Vertex version is dropped")
        try expect(name(nil, nil, "Claude Sonnet 5.5 (Medium)") == "claude-sonnet-5-5", "Claude display names map onto Anthropic ids")
        try expect(name("Gemini-4-Neon-XHigh", nil, nil) == "gemini-4-neon", "a selector's thinking level is dropped")
        try expect(name(nil, nil, nil) == "antigravity", "no name at all")
    }

    static func antigravityAdapterReadsDesktopAndCLIConversationsIncrementally() async throws {
        let dir = try makeTempDirectory("antigravity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("gemini")
        let desktopDir = root.appendingPathComponent("antigravity/conversations")
        let cliDir = root.appendingPathComponent("antigravity-cli/conversations")
        for directory in [desktopDir, cliDir, root.appendingPathComponent("tmp")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let desktop = desktopDir.appendingPathComponent("desk-1.db").path
        let cli = cliDir.appendingPathComponent("cli-1.db").path
        agyExec(root.appendingPathComponent("antigravity/conversation_summaries.db").path, "")
        agyExec(root.appendingPathComponent("tmp/other.db").path, "")
        agyExec(desktop, "INSERT INTO steps (idx, metadata) VALUES (1, \(agyHex(agyStep(createdAt: 1_795_000_435))));")
        agyInsert(desktop, idx: 0, agyGeneration(requestId: "d-0", messageId: "rd-0", input: 14000, output: 40, thinking: 27))
        agyInsert(desktop, idx: 1, agyGeneration(requestId: "d-1", messageId: "rd-1", input: 15000, output: 20, cacheRead: 13000, steps: [3], extraAttempts: [("rd-1a", 400)], createdAt: 1_795_000_500))
        agyInsert(cli, idx: 0, agyGeneration(requestId: "c-0", messageId: "rc-0", input: 10300, output: 38, createdAt: 1_795_000_289))
        try expect(AntigravityUsageAdapter.discoverDatabases(roots: [root.path]) == [cli, desktop], "both apps' conversations are found, and nothing else")

        let adapter = AntigravityUsageAdapter(defaultRoots: [root.path])
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let source = UsageSource(tool: .antigravity, name: "t", accountId: "a", apiKeyIdentity: "i")
        func pass(fullScan: Bool = false) async throws -> [String: UsageRecord] {
            let records = try await adapter.refresh(source: source, pricing: UsageStore.defaultPricing(), cursorStore: repo, fullScan: fullScan)
            return Dictionary(records.map { ($0.requestId ?? "", $0) }, uniquingKeysWith: { first, _ in first })
        }

        let first = try await pass()
        try expect(Set(first.keys) == ["request:d-0", "request:d-1", "request:d-1:attempt:rd-1a", "request:c-0"], "one record per call, plus the failed attempt")
        let d0 = first["request:d-0"]
        try expect(d0?.source == .antigravity && d0?.apiKeyHash == "antigravity" && d0?.accountId == "desk-1" && d0?.model == "gemini-4-carbon", "a desktop record names its app and conversation")
        try expect(d0?.inputTokens == 14000 && d0?.outputTokens == 40 && d0?.estimatedCost == Decimal(string: "0.0568"), "tokens and cost")
        try expect(abs((d0?.timestamp.timeIntervalSince1970 ?? 0) - 1_795_000_435.137) < 0.001, "a call without a start time takes its step's")
        try expect(first["request:c-0"]?.apiKeyHash == "antigravity-cli" && first["request:c-0"]?.timestamp.timeIntervalSince1970 == 1_795_000_289.5, "a CLI record names the CLI")
        try expect(first["request:d-1:attempt:rd-1a"]?.inputTokens == 400, "a failed attempt with its own usage is counted")
        try expect(first["request:d-1"]?.inputTokens == 15000 && first["request:d-1"]?.cacheTokens == 13000 && first["request:d-1"]?.totalTokens == 28020, "input is the uncached part; cache reads are added once")
        let second = try await pass()
        try expect(second.isEmpty, "an unchanged conversation is not read again")

        agyInsert(desktop, idx: 2, agyGeneration(requestId: "d-2", messageId: "rd-2", input: 16000, output: 10, steps: [5], createdAt: 1_795_000_600))
        let third = try await pass()
        try expect(Set(third.keys) == ["request:d-1", "request:d-1:attempt:rd-1a", "request:d-2"], "a new call is read, and the newest row before it again")
        agyInsert(desktop, idx: 3, agyGeneration(requestId: "d-3", messageId: "rd-3", input: 0, output: 0, steps: [7], usage: false))
        let fourth = try await pass()
        try expect(Set(fourth.keys) == ["request:d-2"], "a call still running adds nothing yet")
        agyInsert(desktop, idx: 3, agyGeneration(requestId: "d-3", messageId: "rd-3", input: 17000, output: 12, steps: [7], createdAt: 1_795_000_700))
        let fifth = try await pass()
        try expect(Set(fifth.keys) == ["request:d-3"], "once it has finished, its usage is read")

        agyExec(desktop, "DELETE FROM gen_metadata;")
        for i in 0...3 {
            agyInsert(desktop, idx: i, agyGeneration(requestId: "e-\(i)", messageId: "re-\(i)", input: 1000, output: 10, createdAt: 1_795_001_000 + i))
        }
        let rewound = try await pass()
        try expect(Set(rewound.keys) == ["request:e-0", "request:e-1", "request:e-2", "request:e-3"], "a rewound and re-grown conversation is read from the start")
        let full = try await pass(fullScan: true)
        try expect(full.count == 5 && full["request:c-0"] != nil, "a full scan reads every conversation")
    }

    static func antigravityPricingIsSeededForUpgradingUsers() throws {
        let olderTools = Set(ToolKind.allCases.filter { $0 != .antigravity }.map(\.rawValue))
        let seeded = UsageStore.defaultPricingForNewlySeenTools(knownTools: olderTools)
        try expect(!seeded.isEmpty && seeded.allSatisfy { $0.tool == .antigravity } && seeded.contains { $0.model == "gemini-4-carbon" }, "an upgrade seeds the Antigravity rows")
        let record = UsageRecord(source: .antigravity, accountId: "a", apiKeyHash: "antigravity", model: "gemini-3.8-flash", timestamp: Date(), inputTokens: 1_000_000, outputTokens: 1_000_000, cacheTokens: 0, rawSource: "r")
        try expect(PricingEngine.estimate(record: record, pricing: UsageStore.defaultPricing()) == 9, "gemini-3.8-flash is priced at its list price")
        try expect(AdapterRegistry().adapter(for: .antigravity) is AntigravityUsageAdapter, "the adapter is registered")
    }

    // MARK: - Rebuild keeps history; safety snapshots

    /// A fresh directory for one check; the check removes it.
    static func makeTempDirectory(_ label: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func claudeUsageLine(messageId: String, input: Int) -> String {
        #"{"type":"assistant","uuid":"u-\#(messageId)","timestamp":"2026-05-11T19:59:41.206Z","message":{"id":"\#(messageId)","model":"claude-sonnet-4.5","usage":{"input_tokens":\#(input),"output_tokens":20}}}"#
    }

    /// A store that reads Claude logs from `<directory>/logs/*.jsonl`, with its database in `directory`.
    static func makeClaudeStore(in directory: URL) throws -> (store: UsageStore, repo: PersistentUsageRepository, logs: URL) {
        let logs = directory.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let repo = PersistentUsageRepository(dbURL: directory.appendingPathComponent("usage.sqlite"))
        let adapter = LocalJSONLUsageAdapter(tool: .claudeCode, displayName: "Claude Test", defaultGlobPatterns: [logs.path + "/*.jsonl"], parser: LocalUsageParser.parseClaudeLine)
        let store = UsageStore(repository: repo, registry: AdapterRegistry(adapters: [.claudeCode: adapter]), widgetSummaryURL: nil)
        return (store, repo, logs)
    }

    static func staleClaudeRecord(requestId: String, rawSource: String) -> UsageRecord {
        UsageRecord(source: .claudeCode, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(timeIntervalSince1970: 1_780_000_000), inputTokens: 1, outputTokens: 1, cacheTokens: 0, requestId: requestId, rawSource: rawSource)
    }

    static func rebuildKeepsRecordsWhoseLogsAreGone() async throws {
        // Claude Code deletes transcripts after 30 days, so for older usage the database is the
        // only copy. A full rebuild must re-read what still exists without dropping the rest, and
        // must snapshot the database before it starts.
        let dir = try makeTempDirectory("rebuild-keep")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, repo, logs) = try makeClaudeStore(in: dir)
        let gone = logs.appendingPathComponent("gone.jsonl")
        try (claudeUsageLine(messageId: "msg-gone", input: 10) + "\n").write(to: gone, atomically: true, encoding: .utf8)
        try (claudeUsageLine(messageId: "msg-kept", input: 20) + "\n").write(to: logs.appendingPathComponent("kept.jsonl"), atomically: true, encoding: .utf8)
        await store.refreshAll()
        try expect(store.records.count == 2, "setup: both logs should be read")

        try FileManager.default.removeItem(at: gone)
        await store.rebuildAllData()
        try expect(Set(store.records.compactMap(\.requestId)) == ["msg-gone", "msg-kept"], "rebuild dropped a record whose log is gone")
        try expect(SafetyBackups.list(for: repo).count == 1, "rebuild should write one safety snapshot first")
    }

    static func rebuildPrunesOnlyStaleRecordsFromRereadLogs() async throws {
        // A record the current parser no longer produces from a log that still exists is a
        // leftover of an older parse and is pruned; a record whose log is gone is kept.
        let dir = try makeTempDirectory("rebuild-prune")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, repo, logs) = try makeClaudeStore(in: dir)
        let log = logs.appendingPathComponent("session.jsonl")
        try (claudeUsageLine(messageId: "msg-live", input: 10) + "\n").write(to: log, atomically: true, encoding: .utf8)
        await store.refreshAll()
        repo.upsert([
            staleClaudeRecord(requestId: "old-parse-key", rawSource: log.path),
            staleClaudeRecord(requestId: "orphan", rawSource: logs.appendingPathComponent("deleted.jsonl").path)
        ])
        await store.rebuildAllData()
        let ids = Set(store.records.compactMap(\.requestId))
        try expect(ids == ["msg-live", "orphan"], "rebuild should prune only the stale record, got \(ids)")
    }

    static func rebuildKeepsRecordsFromRewrittenLogs() async throws {
        // A log shorter than when it was last synced was rewritten rather than appended to; it no
        // longer holds its whole history, so nothing derived from it may be pruned.
        let dir = try makeTempDirectory("rebuild-shrunk")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, repo, logs) = try makeClaudeStore(in: dir)
        let log = logs.appendingPathComponent("session.jsonl")
        try (claudeUsageLine(messageId: "msg-live", input: 10) + "\n").write(to: log, atomically: true, encoding: .utf8)
        await store.refreshAll()
        repo.upsert([staleClaudeRecord(requestId: "old-parse-key", rawSource: log.path)])
        repo.setRefreshCursor(source: .claudeCode, rawSource: log.path, position: 1_000_000)
        await store.rebuildAllData()
        let ids = Set(store.records.compactMap(\.requestId))
        try expect(ids == ["msg-live", "old-parse-key"], "rebuild pruned records of a rewritten log, got \(ids)")
    }

    static func rebuildPruningRequiresAFullReadAndALandedUpsert() throws {
        let file = "/logs/a.jsonl"
        let live = staleClaudeRecord(requestId: "live", rawSource: file)
        let stale = staleClaudeRecord(requestId: "stale", rawSource: file)
        let produced: [ToolKind: Set<String>] = [.claudeCode: [live.dedupeKey]]
        let fullRead: [ToolKind: [String: Int64]] = [.claudeCode: [file: 100]]
        try expect(RebuildPruning.staleKeys(stored: [live, stale], producedKeys: produced, fullyReadFiles: fullRead, previousCursorPositions: [:]) == [stale.dedupeKey], "a fully read, unshrunk log should prune its stale record")
        try expect(RebuildPruning.staleKeys(stored: [live, stale], producedKeys: produced, fullyReadFiles: [:], previousCursorPositions: [:]).isEmpty, "a source that reports no fully read files (SQLite) must never be pruned")
        try expect(RebuildPruning.staleKeys(stored: [stale], producedKeys: produced, fullyReadFiles: fullRead, previousCursorPositions: [:]).isEmpty, "nothing may be pruned when the pass's records did not land in the store")
        try expect(RebuildPruning.staleKeys(stored: [live, stale], producedKeys: produced, fullyReadFiles: fullRead, previousCursorPositions: [RefreshCursorKey(tool: .claudeCode, rawSource: file): 200]).isEmpty, "a log that shrank since the last sync must not be pruned")
        let otherTool = UsageRecord(source: .openClaw, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(), inputTokens: 1, outputTokens: 1, cacheTokens: 0, requestId: "other", rawSource: file)
        try expect(RebuildPruning.staleKeys(stored: [live, otherTool], producedKeys: produced, fullyReadFiles: fullRead, previousCursorPositions: [:]).isEmpty, "a pass must not prune another tool's records")
    }

    static func jsonlAdapterReportsOnlyFullyReadFiles() async throws {
        let dir = try makeTempDirectory("fullread")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.jsonl")
        try (claudeUsageLine(messageId: "m1", input: 10) + "\n").write(to: file, atomically: true, encoding: .utf8)
        let adapter = LocalJSONLUsageAdapter(tool: .claudeCode, displayName: "Claude Test", defaultGlobPatterns: [dir.path + "/*.jsonl"], parser: LocalUsageParser.parseClaudeLine)
        let source = UsageSource(tool: .claudeCode, name: "t", accountId: "a", apiKeyIdentity: "i")
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let full = try await adapter.scan(source: source, pricing: [], cursorStore: repo, fullScan: true)
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? -1
        try expect(full.fullyReadFiles == [file.path: size], "a full scan should report the file it read in full")

        // An incremental pass resumes mid-file, so it has not seen the whole file.
        let handle = try FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        handle.write(Data((claudeUsageLine(messageId: "m2", input: 5) + "\n").utf8))
        try handle.close()
        let incremental = try await adapter.scan(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(incremental.records.map(\.requestId) == ["m2"], "the incremental pass should read only the appended line")
        try expect(incremental.fullyReadFiles.isEmpty, "a resumed read must not claim the whole file")
    }

    static func jsonlAdapterReadsPastInvalidUTF8() async throws {
        // A line that isn't valid UTF-8 used to end the whole file read, silently dropping every
        // record after it — and a full rebuild could then prune those records as stale.
        let dir = try makeTempDirectory("bad-utf8")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.jsonl")
        var data = Data((claudeUsageLine(messageId: "before", input: 1) + "\n").utf8)
        data.append(contentsOf: [0x7B, 0xFF, 0xFE, 0x7D, 0x0A])
        data.append(Data((claudeUsageLine(messageId: "after", input: 2) + "\n").utf8))
        try data.write(to: file)
        let adapter = LocalJSONLUsageAdapter(tool: .claudeCode, displayName: "Claude Test", defaultGlobPatterns: [dir.path + "/*.jsonl"], parser: LocalUsageParser.parseClaudeLine)
        let result = try await adapter.scan(source: UsageSource(tool: .claudeCode, name: "t", accountId: "a", apiKeyIdentity: "i"), pricing: [], cursorStore: nil, fullScan: true)
        try expect(result.records.compactMap(\.requestId) == ["before", "after"], "records after an invalid UTF-8 line must still be read, got \(result.records.compactMap(\.requestId))")
        try expect(result.fullyReadFiles[file.path] == Int64(data.count), "the file should count as read in full")
    }

    static func clearLocalDataKeepsASafetySnapshot() async throws {
        let dir = try makeTempDirectory("clear-snapshot")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        repo.upsert([UsageRecord(source: .hermes, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(), inputTokens: 1, outputTokens: 1, cacheTokens: 0, requestId: "keep-me", rawSource: "r")])
        let store = UsageStore(repository: repo, widgetSummaryURL: nil)
        await store.clearLocalData()
        try expect(store.records.isEmpty, "clear should empty the store")
        let snapshots = SafetyBackups.list(for: repo)
        try expect(snapshots.count == 1, "clear should leave exactly one safety snapshot")
        try expect(PersistentUsageRepository(dbURL: snapshots[0]).all().map(\.requestId) == ["keep-me"], "the snapshot should hold the cleared records")
    }

    static func safetyBackupsKeepOnlyTheNewest() throws {
        let dir = try makeTempDirectory("snapshot-rotation")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let other = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage-2.sqlite"))
        try SafetyBackups.create(of: other, reason: "other")
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var created: [URL] = []
        for day in 0..<(SafetyBackups.keep + 2) {
            created.append(try SafetyBackups.create(of: repo, reason: "test", now: start.addingTimeInterval(Double(day) * 86_400)))
        }
        let kept = SafetyBackups.list(for: repo)
        try expect(kept == Array(created.reversed().prefix(SafetyBackups.keep)), "rotation should keep the newest snapshots, newest first")
        try expect(!FileManager.default.fileExists(atPath: created[0].path), "the oldest snapshot should be deleted")
        try expect(SafetyBackups.list(for: other).count == 1, "another database's snapshots must be left alone")
    }

    // MARK: - WebDAV sync

    static func syncRecord(_ id: String, output: Int = 10, at timestamp: Double = 1_780_000_000, model: String = "m", cost: Decimal = 1) -> UsageRecord {
        UsageRecord(source: .claudeCode, accountId: "a", apiKeyHash: "k", model: model, timestamp: Date(timeIntervalSince1970: timestamp), inputTokens: 5, outputTokens: output, cacheTokens: 0, estimatedCost: cost, requestId: id, rawSource: "/Users/me/.claude/projects/p/s.jsonl")
    }

    /// One full sync of `repo` as device `device`. Returns how many files it uploaded.
    @discardableResult
    static func syncOnce(_ repo: PersistentUsageRepository, as device: String, through folder: MemorySyncFolder) async throws -> Int {
        let sync = UsageSync(folder: folder, repository: repo, device: device)
        return try await sync.publish(sync.merge(sync.fetch()))
    }

    static func requestIds(_ repo: PersistentUsageRepository) -> Set<String> { Set(repo.all().compactMap(\.requestId)) }

    static func syncMergesDevicesAndSettles() async throws {
        let dir = try makeTempDirectory("sync-merge")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = PersistentUsageRepository(dbURL: dir.appendingPathComponent("a.sqlite"))
        let b = PersistentUsageRepository(dbURL: dir.appendingPathComponent("b.sqlite"))
        let folder = MemorySyncFolder()
        a.upsert([syncRecord("a1"), syncRecord("a2", at: 1_781_000_000)])
        b.upsert([syncRecord("b1")])
        let first = try await syncOnce(a, as: "aa", through: folder)
        try expect(first == 2, "one file per week expected")
        try await syncOnce(b, as: "bb", through: folder)
        try await syncOnce(a, as: "aa", through: folder)
        try expect(requestIds(a) == ["a1", "a2", "b1"], "A should have everything")
        try expect(requestIds(b) == ["a1", "a2", "b1"], "B should have everything")
        // Mirrored records are not published again, and re-reading a log (new random ids) is no change.
        a.upsert([syncRecord("a1")])
        let idleA = try await syncOnce(a, as: "aa", through: folder)
        let idleB = try await syncOnce(b, as: "bb", through: folder)
        try expect(idleA == 0 && idleB == 0, "an idle sync must upload nothing")

        // A record still growing when it was first synced is updated; its old file is replaced.
        a.upsert([syncRecord("a1", output: 99)])
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        try expect(b.all().first { $0.requestId == "a1" }?.outputTokens == 99, "B kept a stale copy")
        let names = await folder.files.keys.count
        try expect(names == 3, "replaced files should be deleted")
    }

    static func syncNeverChangesOwnRecords() async throws {
        // Both Macs hold the same record (say, one was set up from the other): each keeps its own.
        let dir = try makeTempDirectory("sync-own")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = PersistentUsageRepository(dbURL: dir.appendingPathComponent("a.sqlite"))
        let b = PersistentUsageRepository(dbURL: dir.appendingPathComponent("b.sqlite"))
        let folder = MemorySyncFolder()
        a.upsert([syncRecord("same", output: 1)])
        b.upsert([syncRecord("same", output: 2)])
        for _ in 0..<2 {
            try await syncOnce(a, as: "aa", through: folder)
            try await syncOnce(b, as: "bb", through: folder)
        }
        try expect(a.all().map(\.outputTokens) == [1], "A's own record changed")
        try expect(b.all().map(\.outputTokens) == [2], "B's own record changed")
        // A rebuild may prune this Mac's records, never mirrored ones.
        b.upsert([syncRecord("b1")])
        try await syncOnce(b, as: "bb", through: folder)
        try await syncOnce(a, as: "aa", through: folder)
        a.deleteRecords(dedupeKeys: a.all().map(\.dedupeKey))
        try expect(requestIds(a) == ["b1"], "pruning must spare mirrored records")
    }

    static func syncRestoresClearedHistoryBeforePublishing() async throws {
        // The server may hold the only copy of older usage. A database that lost it must read it back
        // instead of replacing the file with the little it has left.
        let dir = try makeTempDirectory("sync-restore")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = PersistentUsageRepository(dbURL: dir.appendingPathComponent("a.sqlite"))
        let b = PersistentUsageRepository(dbURL: dir.appendingPathComponent("b.sqlite"))
        let folder = MemorySyncFolder()
        a.upsert([syncRecord("old"), syncRecord("older")])
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        a.clear()
        a.upsert([syncRecord("new")])
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        try expect(requestIds(a) == ["old", "older", "new"], "cleared history did not come back")
        try expect(requestIds(b) == ["old", "older", "new"], "B lost history")

        // Cleared while the upload is still running: what was uploaded must not count as still held.
        a.upsert([syncRecord("newest")])
        let sync = UsageSync(folder: folder, repository: a, device: "aa")
        let outgoing = try await sync.merge(sync.fetch())
        a.clear()
        _ = try await sync.publish(outgoing)
        a.upsert([syncRecord("after")])
        try await syncOnce(a, as: "aa", through: folder)
        try expect(requestIds(a) == ["old", "older", "new", "newest", "after"], "history lost by a clear during a sync")

        // An own file that can't be read is never replaced.
        a.clear()
        a.upsert([syncRecord("x")])
        let name = await folder.files.keys.first { $0.hasPrefix("usage_aa_") }!
        let size = await folder.files[name]!.count
        await folder.set(name, Data(count: size))
        let uploaded = try await syncOnce(a, as: "aa", through: folder)
        let remaining = await folder.files[name]
        try expect(uploaded == 0 && remaining != nil, "an unreadable own file was replaced")
    }

    static func syncDropsRecordsTheirDeviceNoLongerPublishes() async throws {
        // A newer version re-keyed a record on A. Keeping the old copy on B would count it twice.
        let dir = try makeTempDirectory("sync-rekey")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = PersistentUsageRepository(dbURL: dir.appendingPathComponent("a/usage.sqlite"))
        let b = PersistentUsageRepository(dbURL: dir.appendingPathComponent("b/usage.sqlite"))
        let folder = MemorySyncFolder()
        a.upsert([syncRecord("old-key"), syncRecord("kept")])
        b.upsert([syncRecord("b1")])
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        a.deleteRecords(dedupeKeys: [syncRecord("old-key").dedupeKey])
        a.upsert([syncRecord("new-key")])
        try await syncOnce(a, as: "aa", through: folder)
        try expect(SafetyBackups.list(for: b).count == 1, "a snapshot before A's data first came in")
        try await syncOnce(b, as: "bb", through: folder)
        try expect(requestIds(b) == ["new-key", "kept", "b1"], "B should follow A's re-keyed record")
        try expect(SafetyBackups.list(for: b).count == 2, "a deletion needs a snapshot first")
        try await syncOnce(a, as: "aa", through: folder)
        try expect(requestIds(a) == ["new-key", "kept", "b1"], "the pruned record must not come back")

        // A record that moved into the next week, leaving its old week empty: the old file is replaced
        // too (instead of being downloaded again on every sync), and pruning it later reaches B.
        let boundary = 2951 * 604_800.0 // a week nothing else is in
        a.upsert([syncRecord("mover", at: boundary - 100)])
        try await syncOnce(a, as: "aa", through: folder)
        a.upsert([syncRecord("mover", at: boundary + 3500)])
        try await syncOnce(a, as: "aa", through: folder)
        let readsBefore = await folder.reads
        try await syncOnce(a, as: "aa", through: folder)
        let readsAfter = await folder.reads
        try expect(readsAfter == readsBefore, "an idle sync downloaded files")
        let carriers = try await folder.files.values.filter { data in
            try BackupService.decode((data as NSData).decompressed(using: .zlib) as Data).records.contains { $0.requestId == "mover" }
        }
        try expect(carriers.count == 1, "the emptied week's file should no longer hold the record")
        try await syncOnce(b, as: "bb", through: folder)
        a.deleteRecords(dedupeKeys: [syncRecord("mover").dedupeKey])
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        try expect(!requestIds(b).contains("mover"), "a pruned record stayed on B")
        // Moved into a week this Mac has no file for yet, and pruned there before the next sync.
        a.upsert([syncRecord("jumper", at: boundary - 100)])
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        a.upsert([syncRecord("jumper", at: boundary + 604_800 + 3500)])
        a.deleteRecords(dedupeKeys: [syncRecord("jumper").dedupeKey])
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        try expect(!requestIds(b).contains("jumper"), "a record pruned in a week without a file stayed on B")
    }

    static func syncIgnoresCutOffUploadsAndForeignFiles() async throws {
        let dir = try makeTempDirectory("sync-partial")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = PersistentUsageRepository(dbURL: dir.appendingPathComponent("a.sqlite"))
        let b = PersistentUsageRepository(dbURL: dir.appendingPathComponent("b.sqlite"))
        let folder = MemorySyncFolder()
        a.upsert([syncRecord("a1")])
        try await syncOnce(a, as: "aa", through: folder)
        let (name, data) = await folder.files.first!
        await folder.set(name, data.prefix(data.count / 2))
        await folder.set("notes.txt", Data("hello".utf8))
        try await syncOnce(b, as: "bb", through: folder)
        try expect(b.all().isEmpty, "half a file must not be read")
        try await syncOnce(a, as: "aa", through: folder)
        try await syncOnce(b, as: "bb", through: folder)
        try expect(requestIds(b) == ["a1"], "the cut-off file should have been uploaded again")
        let names = await Set(folder.files.keys)
        try expect(names.contains("notes.txt") && names.count == 2, "only own outdated files may be deleted")
    }

    static func syncBringsBackWhatAnyDeviceStillHolds() async throws {
        // A new, empty server, and A lost its older records: B passes them on, whole weeks and parts.
        let dir = try makeTempDirectory("sync-adopt")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = PersistentUsageRepository(dbURL: dir.appendingPathComponent("a.sqlite"))
        let b = PersistentUsageRepository(dbURL: dir.appendingPathComponent("b.sqlite"))
        let old = MemorySyncFolder()
        a.upsert([syncRecord("ancient", at: 1_770_000_000), syncRecord("older"), syncRecord("recent")])
        try await syncOnce(a, as: "aa", through: old)
        try await syncOnce(b, as: "bb", through: old)

        let reinstalled = PersistentUsageRepository(dbURL: dir.appendingPathComponent("a2.sqlite"))
        reinstalled.upsert([syncRecord("recent")])
        let new = MemorySyncFolder()
        for _ in 0..<2 {
            try await syncOnce(reinstalled, as: "aa", through: new)
            try await syncOnce(b, as: "bb", through: new)
        }
        try expect(requestIds(reinstalled) == ["ancient", "older", "recent"], "B should have handed A's history back")
        try expect(requestIds(b) == ["ancient", "older", "recent"], "a record missing from a file must not be deleted")
        let idleA = try await syncOnce(reinstalled, as: "aa", through: new)
        let idleB = try await syncOnce(b, as: "bb", through: new)
        try expect(idleA == 0 && idleB == 0, "the devices should settle")
    }

    static func syncRestoresRecordsLostWithoutARetraction() async throws {
        // Rows gone from the database by anything but `deleteRecords` (here: a raw SQL delete, as an older
        // app version would do) are read back instead of disappearing from the server.
        let dir = try makeTempDirectory("sync-lost-rows")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.sqlite")
        let a = PersistentUsageRepository(dbURL: url)
        let folder = MemorySyncFolder()
        a.upsert([syncRecord("one"), syncRecord("two")])
        try await syncOnce(a, as: "aa", through: folder)
        var db: OpaquePointer?
        sqlite3_open(url.path, &db)
        sqlite3_exec(db, "DELETE FROM usage_records", nil, nil, nil)
        sqlite3_close(db)
        a.upsert([syncRecord("three")])
        try await syncOnce(a, as: "aa", through: folder)
        try expect(requestIds(a) == ["one", "two", "three"], "lost rows should come back from the server")
        // Usage recorded between reading and merging waits for the next sync; a clear there loses nothing.
        let sync = UsageSync(folder: folder, repository: a, device: "aa")
        let incoming = try await sync.fetch()
        a.clear()
        a.upsert([syncRecord("four")])
        let outgoing = try sync.merge(incoming)
        let uploaded = try await sync.publish(outgoing)
        try expect(uploaded == 0, "a file must not be replaced without having been read back")
        try await syncOnce(a, as: "aa", through: folder)
        try expect(requestIds(a) == ["one", "two", "three", "four"], "a clear during a sync lost history")
    }

    static func asBackupRecords(_ records: [UsageRecord], in dir: URL) throws -> [UsageBackup.Record] {
        let source = PersistentUsageRepository(dbURL: dir.appendingPathComponent("source-\(UUID().uuidString).sqlite"))
        source.upsert(records)
        return try source.exportBackup().records
    }

    static func importGivesFallbackPricedRecordsThisMacsPrice() async throws {
        // An exporter without a price for the model (an older Windows exporter) wrote the $3 / $15 /
        // $0.30 fallback cost. Imported, the record is this Mac's own and gets its price; a real cost
        // and a model this Mac can't price either stay as they are.
        let dir = try makeTempDirectory("import-reprice")
        defer { try? FileManager.default.removeItem(at: dir) }
        let records = try asBackupRecords([pricingRecord("fallback", model: "priced-here"), pricingRecord("reported", model: "priced-here", cost: 7), pricingRecord("unknown", model: "nowhere")], in: dir)
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let store = UsageStore(repository: repo, registry: AdapterRegistry(adapters: [:]), widgetSummaryURL: nil)
        store.setPricing(ModelPricing(tool: .codeX, model: "priced-here", inputPerMillion: 1, outputPerMillion: 2, cachePerMillion: 0.1))
        let preview = BackupImportPreview(backup: UsageBackup(exportedAt: Date(), appVersion: nil, records: records, pricing: [], budgets: []), existingKeys: [])
        let added = try await store.applyImport(preview, restoreSettings: false)
        let costs = Dictionary(uniqueKeysWithValues: repo.all().map { ($0.requestId ?? "", NSDecimalNumber(decimal: $0.estimatedCost).doubleValue) })
        try expect(added == 3, "all three records should be imported")
        try expect(abs(costs["fallback"]! - 1.4) < 1e-9, "the fallback cost should use this Mac's price, got \(costs)")
        try expect(costs["reported"] == 7 && abs(costs["unknown"]! - 5.1) < 1e-9, "other costs must not change, got \(costs)")
    }

    static func fallbackRepairUsesOnlyDefaultPrices() throws {
        // The one-time repair re-prices with rows the user never changed; an edited row stays out.
        var pricing = UsageStore.defaultPricing()
        let opus = pricing.firstIndex { $0.tool == .claudeCode && $0.model == "claude-opus-5-5" }!
        let atDefaults = UsageStore.modelsAtDefaultPrices(pricing)
        try expect(atDefaults.contains("claude-opus-5-5") && atDefaults.contains("gpt-6-astra"), "unedited default rows count")
        pricing[opus].outputPerMillion = 99
        pricing.append(ModelPricing(tool: .codeX, model: "my-own-model", inputPerMillion: 1, outputPerMillion: 1, cachePerMillion: 1))
        let after = UsageStore.modelsAtDefaultPrices(pricing)
        try expect(!after.contains("claude-opus-5-5") && !after.contains("my-own-model") && after.contains("gpt-6-astra"), "edited and user-added rows are left out")
        // A row an earlier version seeded at a since-corrected price is still a default.
        let gpt55 = pricing.firstIndex { $0.tool == .codeX && $0.model == "gpt-5.5" }!
        pricing[gpt55].outputPerMillion = 20
        try expect(UsageStore.modelsAtDefaultPrices(pricing).contains("gpt-5.5"), "a superseded default counts as a default")
        pricing[gpt55].outputPerMillion = 25
        try expect(!UsageStore.modelsAtDefaultPrices(pricing).contains("gpt-5.5"), "any other value is an edit")
    }

    static func repricingLeavesMirroredRecordsAlone() async throws {
        // Costs travel with synced records: the device they come from prices them.
        let dir = try makeTempDirectory("reprice-mirrored")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        repo.upsert([pricingRecord("own", model: "m1")])
        try repo.mirrorRecords(try asBackupRecords([pricingRecord("theirs", model: "m1")], in: dir), device: "bb", adopting: [], deleting: [])
        let store = UsageStore(repository: repo, registry: AdapterRegistry(adapters: [:]), widgetSummaryURL: nil)
        store.setPricing(ModelPricing(tool: .codeX, model: "m1", inputPerMillion: 1, outputPerMillion: 2, cachePerMillion: 0.1))
        _ = await store.repriceFallbackPricedRecords(previouslyPricedModels: nil)
        let costs = Dictionary(uniqueKeysWithValues: repo.all().map { ($0.requestId ?? "", NSDecimalNumber(decimal: $0.estimatedCost).doubleValue) })
        try expect(abs(costs["own"]! - 1.4) < 1e-9, "this Mac's record should be re-priced")
        try expect(abs(costs["theirs"]! - 5.1) < 1e-9, "a mirrored record must keep its device's cost")
    }

    static func webDAVListingParsesNamesAndSizes() throws {
        // Prefixes, absolute hrefs, escapes and a missing size all occur in the wild.
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:" xmlns:lp1="DAV:">
          <D:response><D:href>/dav/TokenScope/</D:href><D:propstat><D:prop/><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
          <D:response><D:href>https://example.com/dav/TokenScope/a%20b.txt</D:href><D:propstat><D:prop><lp1:getcontentlength>42</lp1:getcontentlength></D:prop></D:propstat></D:response>
          <D:response><D:href>/dav/TokenScope/c.txt</D:href></D:response>
        </D:multistatus>
        """
        let items = WebDAVClient.parseListing(Data(xml.utf8)) ?? []
        try expect(items.map(\.name) == ["TokenScope", "a b.txt", "c.txt"], "names mismatch")
        try expect(items.map(\.size) == [nil, 42, nil], "sizes mismatch")
        try expect(WebDAVClient.parseListing(Data("<html><br></html>".utf8)) == nil, "a web page is not a listing")
        let file = SyncFile(device: "0a1b", week: 2943, revision: 7, digest: "ff00", byteCount: 1234)
        try expect(SyncFile(name: file.name) == file, "file name round trip")
        try expect((try? WebDAVClient(server: "https://me:secret@example.com/", folder: "", username: "", password: "")) == nil, "credentials in the address would be saved in the clear")
        try expect((try? WebDAVClient(server: "example.com/dav", folder: "", username: "", password: "")) == nil, "an address needs a scheme")
    }

    // MARK: - Full backup & restore

    /// Records that exercise every field: fractional timestamps, a Decimal cost, cache creation,
    /// and a nil request id (fallback dedupe key).
    static func backupSampleRecords() -> [UsageRecord] {
        [
            UsageRecord(source: .claudeCode, accountId: "acct", apiKeyHash: "key", model: "claude-opus-4-7", timestamp: Date(timeIntervalSince1970: 1_779_949_788.924), inputTokens: 70_082, outputTokens: 743, cacheTokens: 512, cacheCreationTokens: 200, estimatedCost: Decimal(string: "0.221391")!, requestId: "msg_01", rawSource: "/Users/me/.claude/projects/p/s.jsonl"),
            UsageRecord(source: .codeX, accountId: "Codex Local", apiKeyHash: "local-codex", model: "gpt-5.5", timestamp: Date(timeIntervalSince1970: 1_780_000_123.456789), inputTokens: 1, outputTokens: 2, cacheTokens: 3, estimatedCost: Decimal(string: "0.000000123")!, requestId: nil, rawSource: "/Users/me/.codex/sessions/r.jsonl"),
            UsageRecord(source: .hermes, accountId: "u", apiKeyHash: "p", model: "m", timestamp: Date(timeIntervalSince1970: 1_700_000_000), inputTokens: 5, outputTokens: 0, cacheTokens: 0, estimatedCost: 12.5, requestId: "", rawSource: "~/.hermes/state.db:sessions")
        ]
    }

    static func backupRoundTripsEveryFieldExactly() throws {
        let dir = try makeTempDirectory("backup-roundtrip")
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = PersistentUsageRepository(dbURL: dir.appendingPathComponent("source.sqlite"))
        source.upsert(backupSampleRecords())
        source.savePricing([ModelPricing(tool: .codeX, model: "gpt-5.5", inputPerMillion: Decimal(string: "1.25")!, outputPerMillion: 10, cachePerMillion: Decimal(string: "0.125")!)])
        source.saveBudgets([BudgetRule(period: .daily, tokenLimit: 123_456, costLimit: Decimal(string: "7.89")!)])
        let exportedAt = Date(timeIntervalSince1970: 1_790_000_000)
        let backup = try source.exportBackup(exportedAt: exportedAt)
        let file = dir.appendingPathComponent("backup.json")
        try BackupService.write(backup, to: file)
        let reread = try BackupService.read(from: file)
        try expect(reread == backup, "the backup file should read back identically")

        let restored = PersistentUsageRepository(dbURL: dir.appendingPathComponent("restored.sqlite"))
        let inserted = try restored.importBackupRecords(reread.records)
        try expect(inserted == 3, "every record should be imported into an empty database")
        try restored.restoreSettings(pricing: reread.pricing, budgets: reread.budgets)
        let roundTripped = try restored.exportBackup(exportedAt: exportedAt)
        try expect(roundTripped == backup, "the restored database should match the original row for row")
        try expect(Set(restored.all()) == Set(source.all()), "restored records should equal the originals in every field")
    }

    static func backupImportNeverChangesExistingRecords() throws {
        let dir = try makeTempDirectory("backup-merge")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let local = UsageRecord(source: .claudeCode, accountId: "a", apiKeyHash: "k", model: "m", timestamp: Date(timeIntervalSince1970: 1_780_000_000), inputTokens: 100, outputTokens: 1, cacheTokens: 0, requestId: "shared", rawSource: "/logs/a.jsonl")
        repo.upsert([local])
        var importedCopy = UsageBackup.Record(dedupeKey: local.dedupeKey, id: UUID().uuidString, source: "ClaudeCode", accountId: "a", apiKeyHash: "k", model: "m", timestamp: 1_780_000_000, inputTokens: 999, outputTokens: 1, cacheTokens: 0, cacheCreationTokens: 0, estimatedCost: 9, requestId: "shared", rawSource: "/elsewhere/a.jsonl")
        let added = UsageBackup.Record(dedupeKey: "ClaudeCode::request::new", id: UUID().uuidString, source: "ClaudeCode", accountId: "a", apiKeyHash: "k", model: "m", timestamp: 1_780_000_100, inputTokens: 7, outputTokens: 1, cacheTokens: 0, cacheCreationTokens: 0, estimatedCost: 0, requestId: "new", rawSource: "/elsewhere/b.jsonl")
        let backup = UsageBackup(exportedAt: Date(), appVersion: nil, records: [importedCopy, added, added], pricing: [], budgets: [])
        let preview = BackupImportPreview(backup: backup, existingKeys: try repo.allDedupeKeys())
        try expect(preview.newRecordCount == 1 && preview.existingRecordCount == 1, "preview should count one new and one existing record")
        let inserted = try repo.importBackupRecords(backup.records)
        try expect(inserted == 1, "only the new record should be inserted")
        let stored = Dictionary(uniqueKeysWithValues: repo.all().map { ($0.dedupeKey, $0) })
        try expect(stored[local.dedupeKey]?.inputTokens == 100, "an existing record must keep its local values")
        try expect(stored["ClaudeCode::request::new"]?.inputTokens == 7, "the new record should be stored")
        importedCopy.inputTokens = 1
        let reinserted = try repo.importBackupRecords([importedCopy, added])
        try expect(reinserted == 0, "re-importing must add nothing")
    }

    static func backupRejectsForeignNewerAndTruncatedFiles() throws {
        func error(decoding json: String) -> BackupError? {
            do { _ = try BackupService.decode(Data(json.utf8)); return nil } catch { return error as? BackupError }
        }
        try expect(error(decoding: "{}") == .notABackup, "an unrelated JSON object is not a backup")
        try expect(error(decoding: "[1,2]") == .notABackup, "a JSON array is not a backup")
        try expect(error(decoding: #"{"format":"tokenscope-backup","formatVersion":99}"#) == .newerFormat(99), "a newer format must be refused")
        var truncated = try JSONSerialization.jsonObject(with: BackupService.encode(UsageBackup(exportedAt: Date(), appVersion: nil, records: [], pricing: [], budgets: []))) as! [String: Any]
        truncated["recordCount"] = 5
        let truncatedJSON = String(data: try JSONSerialization.data(withJSONObject: truncated), encoding: .utf8)!
        try expect(error(decoding: truncatedJSON) == .incomplete(expected: 5, found: 0), "a record-count mismatch must be reported as incomplete")

        let dir = try makeTempDirectory("backup-foreign")
        defer { try? FileManager.default.removeItem(at: dir) }
        let foreign = dir.appendingPathComponent("other.sqlite")
        try SQLiteTestDB(path: foreign.path).exec("CREATE TABLE notes (body TEXT)")
        do {
            _ = try BackupService.read(from: foreign)
            throw TestFailure("a database without usage_records must not be accepted")
        } catch let error as BackupError {
            try expect(error == .notABackup, "foreign database should be reported as not a backup")
        }
    }

    static func backupKeepsRecordsOfUnknownTools() throws {
        // A backup from a newer app may hold a tool this version doesn't know. Its rows are stored
        // (invisible until an update) and carried into later backups instead of being dropped.
        let dir = try makeTempDirectory("backup-unknown-tool")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let future = UsageBackup.Record(dedupeKey: "FutureTool::request::1", id: UUID().uuidString, source: "FutureTool", accountId: "a", apiKeyHash: "k", model: "m", timestamp: 1_780_000_000, inputTokens: 1, outputTokens: 1, cacheTokens: 0, cacheCreationTokens: 0, estimatedCost: 0, requestId: "1", rawSource: "r")
        let preview = BackupImportPreview(backup: UsageBackup(exportedAt: Date(), appVersion: nil, records: [future], pricing: [], budgets: []), existingKeys: [])
        try expect(preview.unsupportedToolRecordCount == 1, "preview should flag the unknown tool")
        let inserted = try repo.importBackupRecords([future])
        try expect(inserted == 1, "the unknown tool's record should be stored")
        try expect(repo.all().isEmpty, "this version cannot display it yet")
        let next = try repo.exportBackup()
        try expect(next.records == [future], "it must survive into the next backup unchanged")
    }

    static func storeRestoresFromSafetySnapshot() async throws {
        // End to end: clearing writes a snapshot; importing that snapshot brings every record back,
        // and the snapshot file itself is never modified by being read.
        let dir = try makeTempDirectory("backup-restore-snapshot")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        repo.upsert(backupSampleRecords())
        let store = UsageStore(repository: repo, widgetSummaryURL: nil)
        store.selectedRange = .today
        let exported = try await store.exportBackup(to: dir.appendingPathComponent("full.json"))
        try expect(exported == 3, "a full backup must include records outside the active filter")

        let original = Set(repo.all())
        await store.clearLocalData()
        guard let snapshot = SafetyBackups.list(for: repo).first else { throw TestFailure("clear should have written a snapshot") }
        let before = try Data(contentsOf: snapshot)
        let preview = try await store.prepareImport(from: snapshot)
        try expect(preview.newRecordCount == 3, "every cleared record should be importable from the snapshot")
        let added = try await store.applyImport(preview, restoreSettings: false)
        try expect(added == 3, "import should add every record back")
        try expect(Set(store.records) == original, "restored records should equal the cleared ones in every field")
        let after = try Data(contentsOf: snapshot)
        try expect(after == before, "reading a snapshot must not modify it")
    }

    // MARK: - Codex dedupe key

    static let codexTokenLine = #"{"timestamp":"2026-06-06T09:30:23.500Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3,"total_tokens":20}}}}"#

    static var codexEventDate: Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: "2026-06-06T09:30:23.500Z")!
    }

    /// The request id the previous parser wrote for `codexTokenLine` at `path`: the full path, then
    /// the event's timestamp and token counts (input already net of cached).
    static func legacyCodexRequestId(path: String) -> String {
        "\(path)#\(codexEventDate.timeIntervalSince1970)#10#3#7"
    }

    static func legacyCodexRecord(path: String) -> UsageRecord {
        UsageRecord(source: .codeX, accountId: "Codex Local", apiKeyHash: "local-codex", model: "gpt-5.5", timestamp: codexEventDate, inputTokens: 10, outputTokens: 3, cacheTokens: 7, requestId: legacyCodexRequestId(path: path), rawSource: path)
    }

    static func sqliteCount(_ path: String) throws -> Int {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw TestFailure("cannot open \(path)") }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM usage_records", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else { throw TestFailure("cannot count rows in \(path)") }
        return Int(sqlite3_column_int64(statement, 0))
    }

    static func codexKeyIgnoresTheSessionFilesDirectory() throws {
        // Codex moves a session's file to archived_sessions/ when it is archived; the same events
        // must keep the same key there.
        let live = LocalUsageParser.parseCodexLine(codexTokenLine, filePath: "/Users/me/.codex/sessions/2026/06/06/rollout-A.jsonl", pricing: [])
        let archived = LocalUsageParser.parseCodexLine(codexTokenLine, filePath: "/Users/me/.codex/archived_sessions/rollout-A.jsonl", pricing: [])
        try expect(live != nil && live?.dedupeKey == archived?.dedupeKey, "an archived session must keep its records' keys")
        try expect(live?.requestId?.hasPrefix("rollout-A.jsonl#") == true, "the key should start with the session file name")
        try expect(live?.rawSource == "/Users/me/.codex/sessions/2026/06/06/rollout-A.jsonl", "rawSource keeps the full path")
    }

    static func codexKeyIgnoresTheZstSuffix() throws {
        // Codex 0.173+ compresses a cold session's rollout-A.jsonl into rollout-A.jsonl.zst; its
        // events must keep the keys they were stored under.
        let plain = LocalUsageParser.parseCodexLine(codexTokenLine, filePath: "/Users/me/.codex/sessions/2026/06/06/rollout-A.jsonl", pricing: [])
        let compressed = LocalUsageParser.parseCodexLine(codexTokenLine, filePath: "/Users/me/.codex/sessions/2026/06/06/rollout-A.jsonl.zst", pricing: [])
        try expect(plain != nil && plain?.dedupeKey == compressed?.dedupeKey, "a compressed session must keep its records' keys")
        try expect(compressed?.rawSource == "/Users/me/.codex/sessions/2026/06/06/rollout-A.jsonl.zst", "rawSource names the compressed file")
        try expect(CodexDedupeKey.migratedRequestId("/old/rollout-A.jsonl.zst#1#2#3#4", rawSource: "/old/rollout-A.jsonl.zst") == "rollout-A.jsonl#1#2#3#4", "migrated ids drop the .zst too")
    }

    static func codexAdapterReadsCompressedSessionsOnce() async throws {
        let turnContext = #"{"timestamp":"2026-06-13T16:45:32.000Z","type":"turn_context","payload":{"turn_id":"t1","model":"gpt-5.5"}}"#
        let tokenA = #"{"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3,"total_tokens":20}}}}"#
        let tokenB = #"{"timestamp":"2026-06-13T16:46:10.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":25,"cached_input_tokens":5,"output_tokens":4,"total_tokens":29}}}}"#
        let dir = try makeTempDirectory("codex-zst")
        defer { try? FileManager.default.removeItem(at: dir) }
        let sessions = dir.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let plain = sessions.appendingPathComponent("rollout-A.jsonl")
        let compressed = sessions.appendingPathComponent("rollout-A.jsonl.zst")
        let adapter = AdapterRegistry.defaultAdapters()[.codeX]!
        let source = UsageSource(tool: .codeX, name: "Codex Test", accountId: "acc", apiKeyIdentity: "id", localLogPath: sessions.path)
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))

        // Read while the session is live.
        try (turnContext + "\n" + tokenA + "\n").write(to: plain, atomically: true, encoding: .utf8)
        let live = try await adapter.scan(source: source, pricing: [], cursorStore: repo, fullScan: false)
        repo.upsert(live.records)
        try expect(live.records.count == 1, "the live session should give one record")

        // Token B is appended, then Codex compresses the file before the next pass: reading resumes
        // where the .jsonl left off, with its model.
        let whole = turnContext + "\n" + tokenA + "\n" + tokenB + "\n"
        try Data(storedZstdFrame(whole)).write(to: compressed)
        try FileManager.default.removeItem(at: plain)
        let resumed = try await adapter.scan(source: source, pricing: [], cursorStore: repo, fullScan: false)
        repo.upsert(resumed.records)
        try expect(resumed.records.count == 1 && resumed.records.first?.inputTokens == 20, "the compressed log should resume after its predecessor's cursor, got \(resumed.records.map(\.inputTokens))")
        try expect(resumed.records.first?.model == "gpt-5.5", "resuming in the compressed log lost the model")
        try expect(resumed.records.first?.requestId?.hasPrefix("rollout-A.jsonl#") == true, "the key must not include .zst")
        try expect(resumed.fullyReadFiles.isEmpty, "a resumed read is not a full read")

        // A compressed log never grows, so it isn't decompressed again.
        let again = try await adapter.scan(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(again.records.isEmpty, "an unchanged compressed log was read again")

        // A rebuild clears the cursors, but the stored records show the session is in: the compressed
        // log (which Codex may have rewritten) is only marked read.
        repo.clearRefreshCursors()
        let rebuild = try await adapter.scan(source: source, pricing: [], cursorStore: repo, fullScan: true)
        try expect(rebuild.records.isEmpty && rebuild.fullyReadFiles.isEmpty, "a rebuild reparsed a compressed log whose records are stored")
        try expect(repo.refreshCursor(source: .codeX, rawSource: compressed.path) != nil, "the skipped compressed log should be marked read")

        // Never seen before (a fresh database): read whole, with the keys the .jsonl gave.
        let fresh = PersistentUsageRepository(dbURL: dir.appendingPathComponent("fresh.sqlite"))
        let first = try await adapter.scan(source: source, pricing: [], cursorStore: fresh, fullScan: false)
        try expect(Set(first.records.map(\.dedupeKey)) == Set(repo.all().map(\.dedupeKey)) && first.records.count == 2, "a whole compressed log should give the same records")
        try expect(first.records.allSatisfy { $0.model == "gpt-5.5" }, "a whole compressed log lost the model")
        try expect(first.fullyReadFiles[compressed.path] != nil, "a whole compressed log is a full read")

        // A damaged file is skipped, not fatal, and keeps no cursor so it's tried again.
        let damaged = sessions.appendingPathComponent("rollout-B.jsonl.zst")
        try Data(storedZstdFrame(whole).dropLast(5)).write(to: damaged)
        let withDamage = try await adapter.scan(source: source, pricing: [], cursorStore: fresh, fullScan: false)
        try expect(withDamage.records.isEmpty, "a damaged compressed log produced records")
        try expect(fresh.refreshCursor(source: .codeX, rawSource: damaged.path) == nil, "a damaged compressed log must not get a cursor")
    }

    // A fork made at forkSession's time; parentTurn predates it, ownTurn follows it.
    static let forkSession = "019f3ed8-0000-7000-8000-000000000b01"
    static let parentSession = "019f3c00-0000-7000-8000-000000000a01"
    static let parentTurn = "019f3c00-1000-7000-8000-000000000a02"
    static let ownTurn = "019f3ed8-1000-7000-8000-000000000001"

    static func codexRecord(session: String, at timestamp: Date, input: Int, output: Int = 10, cache: Int = 0) -> UsageRecord {
        let path = "/Users/me/.codex/sessions/2026/07/08/rollout-2026-07-08T07-09-31-\(session).jsonl"
        return UsageRecord(source: .codeX, accountId: "Codex Local", apiKeyHash: "local-codex", model: "gpt-5.5", timestamp: timestamp, inputTokens: input, outputTokens: output, cacheTokens: cache, requestId: CodexDedupeKey.requestId(filePath: path, timestamp: timestamp, input: input, output: output, cache: cache), rawSource: path)
    }

    static func codexForkTurnsAreKnownByTheirIds() throws {
        try expect(CodexFork.uuidV7Milliseconds(forkSession) == 0x019f3ed80000, "a UUIDv7 carries its creation time")
        try expect(CodexFork.uuidV7Milliseconds("9b2c3f4e-1a2b-4c3d-8e9f-0a1b2c3d4e5f") == nil, "a UUIDv4 has no time")
        try expect(CodexFork.uuidV7Milliseconds("019f3ed8x0964-7ac3-8809-511eca276756") == nil, "a malformed id is rejected")
        let log = "/x/sessions/2026/07/08/rollout-2026-07-08T07-09-31-\(forkSession).jsonl.zst"
        try expect(CodexFork.isInheritedTurn(turnId: parentTurn, logPath: log), "a turn older than its session is the parent's")
        try expect(!CodexFork.isInheritedTurn(turnId: ownTurn, logPath: log), "a turn made after the fork is the session's own")
        try expect(!CodexFork.isInheritedTurn(turnId: parentTurn, logPath: "/tmp/codex.jsonl"), "without a session id in the name nothing is skipped")
        try expect(!CodexFork.isInheritedTurn(turnId: nil, logPath: log), "a turn without an id is the session's own")
    }

    static func codexAdapterSkipsAForksCopyOfItsParent() async throws {
        let dir = try makeTempDirectory("codex-fork")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("rollout-2026-07-08T07-09-31-\(forkSession).jsonl")
        let lines = [
            #"{"timestamp":"2026-07-07T23:09:31.009Z","type":"session_meta","payload":{"id":"\#(forkSession)","forked_from_id":"\#(parentSession)"}}"#,
            #"{"timestamp":"2026-07-07T23:09:31.010Z","type":"turn_context","payload":{"turn_id":"\#(parentTurn)","model":"gpt-5.4"}}"#,
            #"{"timestamp":"2026-07-07T23:09:31.011Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":900,"cached_input_tokens":0,"output_tokens":9}}}}"#,
            #"{"timestamp":"2026-07-07T23:09:40.000Z","type":"turn_context","payload":{"turn_id":"\#(ownTurn)","model":"gpt-5.5"}}"#,
            #"{"timestamp":"2026-07-07T23:09:44.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":40,"cached_input_tokens":10,"output_tokens":4}}}}"#
        ]
        try (lines.joined(separator: "\n") + "\n").write(to: log, atomically: true, encoding: .utf8)
        let adapter = AdapterRegistry.defaultAdapters()[.codeX]!
        let source = UsageSource(tool: .codeX, name: "Codex Test", accountId: "acc", apiKeyIdentity: "id", localLogPath: log.path)
        let records = try await adapter.refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(records.map(\.inputTokens) == [30], "only the fork's own usage counts, got \(records.map(\.inputTokens))")
        try expect(records.first?.model == "gpt-5.5", "the fork's own turn keeps its model")
    }

    static func storeRemovesStoredCodexForkCopiesAfterASnapshot() async throws {
        let created = Date(timeIntervalSince1970: TimeInterval(CodexFork.uuidV7Milliseconds(forkSession)!) / 1000)
        let parentEvent = codexRecord(session: parentSession, at: created.addingTimeInterval(-3600), input: 900, output: 9, cache: 120)
        let copy = codexRecord(session: forkSession, at: created.addingTimeInterval(0.004), input: 900, output: 9, cache: 120)
        let own = codexRecord(session: forkSession, at: created.addingTimeInterval(6), input: 30, output: 4, cache: 10)
        let lateRepeat = codexRecord(session: forkSession, at: created.addingTimeInterval(30), input: 900, output: 9, cache: 120)
        let unrelatedEarly = codexRecord(session: forkSession, at: created.addingTimeInterval(0.5), input: 31, output: 4, cache: 10)
        try expect(CodexFork.copiedRecordKeys(in: [parentEvent, copy, own, lateRepeat, unrelatedEarly]) == [copy.dedupeKey], "only the copy stamped at the fork that repeats an older event is found")
        try expect(CodexFork.copiedRecordKeys(in: [copy, own]).isEmpty, "without the older event nothing is a copy")

        let dir = try makeTempDirectory("codex-fork-store")
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        repo.upsert([parentEvent, copy, own])
        let store = UsageStore(repository: repo, registry: AdapterRegistry(adapters: [:]), widgetSummaryURL: nil)
        let ran = await store.removeStoredCodexForkCopies()
        try expect(ran, "the removal should run")
        try expect(Set(repo.all().map(\.dedupeKey)) == [parentEvent.dedupeKey, own.dedupeKey], "the copy is deleted, the rest kept")
        try expect(store.records.count == 2, "the store shows the records left")
        try expect(SafetyBackups.list(for: repo).count == 1, "a safety snapshot is written first")
        let ranAgain = await store.removeStoredCodexForkCopies()
        try expect(ranAgain && SafetyBackups.list(for: repo).count == 1, "nothing left to remove: no further snapshot")

        // A backup made before the fix brings the copy (and a new fork with its own copy) back: both stay out.
        let laterFork = "019f4000-0000-7000-8000-000000000002"
        let laterCreated = Date(timeIntervalSince1970: TimeInterval(CodexFork.uuidV7Milliseconds(laterFork)!) / 1000)
        let laterCopy = codexRecord(session: laterFork, at: laterCreated.addingTimeInterval(0.01), input: 30, output: 4, cache: 10)
        let laterOwn = codexRecord(session: laterFork, at: laterCreated.addingTimeInterval(9), input: 77, output: 7, cache: 0)
        let backup = try asBackupRecords([parentEvent, copy, own, laterCopy, laterOwn], in: dir)
        let preview = BackupImportPreview(backup: UsageBackup(exportedAt: Date(), appVersion: nil, records: backup, pricing: [], budgets: []), existingKeys: try repo.allDedupeKeys())
        let added = try await store.applyImport(preview, restoreSettings: false)
        try expect(added == 1 && Set(repo.all().map(\.dedupeKey)) == [parentEvent.dedupeKey, own.dedupeKey, laterOwn.dedupeKey], "an import adds only the fork's own record, got \(added)")
    }

    static func codexKeyMigrationCollapsesArchivedDuplicates() throws {
        let dir = try makeTempDirectory("codex-migration")
        defer { try? FileManager.default.removeItem(at: dir) }
        let archivedDir = dir.appendingPathComponent("archived_sessions")
        try FileManager.default.createDirectory(at: archivedDir, withIntermediateDirectories: true)
        let archived = archivedDir.appendingPathComponent("rollout-A.jsonl")
        try (codexTokenLine + "\n").write(to: archived, atomically: true, encoding: .utf8)
        let moved = dir.appendingPathComponent("sessions/2026/06/06/rollout-A.jsonl").path
        let deletedSession = dir.appendingPathComponent("sessions/2026/05/01/rollout-B.jsonl").path
        let dbURL = dir.appendingPathComponent("usage.sqlite")

        // A database written by the previous version: the archived session is stored under both of
        // its paths, plus another Codex session and a Claude record.
        let claude = staleClaudeRecord(requestId: "msg_1", rawSource: "/logs/c.jsonl")
        PersistentUsageRepository(dbURL: dbURL).upsert([legacyCodexRecord(path: moved), legacyCodexRecord(path: archived.path), legacyCodexRecord(path: deletedSession), claude])

        let migrated = PersistentUsageRepository(dbURL: dbURL)
        let codex = migrated.all().filter { $0.source == .codeX }
        try expect(codex.count == 2, "the two copies of the archived session should collapse into one, got \(codex.count)")
        let fresh = LocalUsageParser.parseCodexLine(codexTokenLine, filePath: archived.path, pricing: [])!
        let kept = codex.first { $0.dedupeKey == fresh.dedupeKey }
        try expect(kept != nil, "the migrated key must equal the key the parser now produces")
        try expect(kept?.rawSource == archived.path, "the copy whose log still exists should be kept")
        try expect(codex.contains { $0.requestId?.hasPrefix("rollout-B.jsonl#") == true }, "a session whose log is gone should be re-keyed, not dropped")
        try expect(migrated.all().contains { $0.dedupeKey == claude.dedupeKey }, "other tools' records must be untouched")

        let snapshots = SafetyBackups.list(for: migrated)
        try expect(snapshots.count == 1 && snapshots[0].lastPathComponent.contains("before-codex-key-migration"), "the migration should snapshot the database first")
        let snapshotRows = try sqliteCount(snapshots[0].path)
        try expect(snapshotRows == 4, "the snapshot should hold the pre-migration rows")
        _ = PersistentUsageRepository(dbURL: dbURL)
        try expect(SafetyBackups.list(for: migrated).count == 1, "re-opening a migrated database must not migrate (or snapshot) again")
    }

    static func codexKeyMigrationPlanDefersToCurrentRows() throws {
        let old = CodexDedupeKey.StoredRow(dedupeKey: "CodeX::request::/a/rollout-A.jsonl#1#2#3#4", requestId: "/a/rollout-A.jsonl#1#2#3#4", rawSource: "/a/rollout-A.jsonl")
        let newKey = "CodeX::request::rollout-A.jsonl#1#2#3#4"
        let plan = CodexDedupeKey.migrationPlan(oldRows: [old], existingKeys: [newKey]) { _ in false }
        try expect(plan.rekey.isEmpty && plan.delete == [old.dedupeKey], "a row already under the new key should win; the old copy is deleted")
        let fresh = CodexDedupeKey.migrationPlan(oldRows: [old], existingKeys: []) { _ in false }
        try expect(fresh.rekey == [CodexDedupeKey.Rekey(oldKey: old.dedupeKey, newKey: newKey, newRequestId: "rollout-A.jsonl#1#2#3#4")] && fresh.delete.isEmpty, "a lone old row should simply be re-keyed")
        try expect(CodexDedupeKey.migratedRequestId("rollout-A.jsonl#1#2#3#4", rawSource: "/a/rollout-A.jsonl") == nil, "a current-format id must be left alone")
        try expect(CodexDedupeKey.migratedRequestId("x.jsonl#1", rawSource: "x.jsonl") == nil, "an id without a directory needs no migration")
    }

    static func backupImportRekeysOldCodexRecords() throws {
        // A backup taken before the key change still holds full-path Codex keys; the import must
        // match them to this database's records instead of adding them a second time.
        let path = "/Users/me/.codex/sessions/2026/06/06/rollout-A.jsonl"
        let legacy = legacyCodexRecord(path: path)
        let record = UsageBackup.Record(dedupeKey: legacy.dedupeKey, id: legacy.id.uuidString, source: "CodeX", accountId: legacy.accountId, apiKeyHash: legacy.apiKeyHash, model: legacy.model, timestamp: legacy.timestamp.timeIntervalSince1970, inputTokens: 10, outputTokens: 3, cacheTokens: 7, cacheCreationTokens: 0, estimatedCost: 0, requestId: legacy.requestId, rawSource: path)
        let current = LocalUsageParser.parseCodexLine(codexTokenLine, filePath: "/elsewhere/archived_sessions/rollout-A.jsonl", pricing: [])!
        let preview = BackupImportPreview(backup: UsageBackup(exportedAt: Date(), appVersion: nil, records: [record], pricing: [], budgets: []), existingKeys: [current.dedupeKey])
        try expect(preview.existingRecordCount == 1 && preview.newRecordCount == 0, "the old-format record should match the existing one")
        try expect(preview.backup.records.first?.dedupeKey == current.dedupeKey, "imported records should carry the current key")
    }


    // MARK: - Kimi Code

    static func kimiWireLine(agent: String = "main", model: String = "kimi-code/k3", input: Int, output: Int = 52, cacheRead: Int = 1600, cacheWrite: Int = 0, time: Int, scope: String = "turn") -> String {
        #"{"type":"usage.record","agentId":"\#(agent)","model":"\#(model)","usage":{"inputOther":\#(input),"output":\#(output),"inputCacheRead":\#(cacheRead),"inputCacheCreation":\#(cacheWrite)},"usageScope":"\#(scope)","time":\#(time)}"#
    }

    static func kimiParserReadsUsageRecords() throws {
        let path = "/Users/x/.kimi-code/sessions/wd_app_1a2b/session_ca42/agents/main/wire.jsonl"
        guard let record = KimiCodeUsage.parseWireLine(kimiWireLine(input: 634, cacheWrite: 12, time: 1_796_769_776_550), filePath: path, pricing: UsageStore.defaultPricing()) else { throw TestFailure("a usage.record line must parse") }
        try expect(record.source == .kimiCode && record.model == "k3" && record.accountId == "session_ca42" && record.apiKeyHash == "kimi-cli", "tool, model, session and home")
        try expect(record.inputTokens == 634 && record.outputTokens == 52 && record.cacheTokens == 1612 && record.cacheCreationTokens == 12 && record.totalTokens == 2298, "uncached input, output and both cache counts")
        try expect(record.timestamp.timeIntervalSince1970 == 1_796_769_776.55, "time is in milliseconds")
        try expect(record.dedupeKey == "KimiCode::request::main|1796769776550|kimi-code/k3|634|52|1600|12", "keyed by content, not by session or path")
        // k3: 3 / 15 / 0.3 per million.
        try expect(abs(NSDecimalNumber(decimal: record.estimatedCost).doubleValue - (634 * 3 + 52 * 15 + 1612 * 0.3) / 1_000_000) < 1e-12, "priced as k3")
        let desktop = "/Users/x/Library/Application Support/kimi-desktop/daimon-share/daimon/runtime/kimi-code/home/sessions/wd_a/session_b/agents/main/wire.jsonl"
        try expect(KimiCodeUsage.parseWireLine(kimiWireLine(model: "k3-agent", input: 1, time: 1), filePath: desktop, pricing: [])?.apiKeyHash == "kimi-desktop", "the desktop app's records are told apart")
        try expect(KimiCodeUsage.parseWireLine(kimiWireLine(input: 0, output: 0, cacheRead: 0, time: 5), filePath: path, pricing: []) == nil, "an all-zero record is skipped")
        try expect(KimiCodeUsage.parseWireLine(#"{"type":"context.append_loop_event","agentId":"main","event":{"type":"step.end","usage":{"inputOther":5,"output":1}},"time":1}"#, filePath: path, pricing: []) == nil, "only usage.record lines count")
        try expect(KimiCodeUsage.modelName("mock") == "mock" && KimiCodeUsage.modelName("") == "kimi", "an alias without a provider is kept")
        let patterns = KimiCodeUsage.defaultGlobPatterns(environment: ["KIMI_CODE_HOME": "/tmp/kimi-home"])
        try expect(patterns.first == "/tmp/kimi-home/sessions/**/wire.jsonl" && patterns.count == 4, "KIMI_CODE_HOME comes first, then the default homes")
    }

    static func kimiAdapterReadsCLIAndDesktopAndCountsForksOnce() async throws {
        let dir = try makeTempDirectory("kimi")
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ relative: String, _ lines: [String]) throws {
            let url = dir.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        let metadata = #"{"type":"metadata","protocol_version":"1.5","created_at":1796769776430}"#
        let first = kimiWireLine(input: 634, time: 1_796_769_776_550)
        let second = kimiWireLine(input: 2_000, cacheRead: 0, time: 1_796_769_790_000, scope: "prediction")
        try write("cli/sessions/wd_app/session_parent/agents/main/wire.jsonl", [metadata, first, second])
        try write("cli/sessions/wd_app/session_parent/agents/sub-1/wire.jsonl", [kimiWireLine(agent: "sub-1", input: 50, time: 1_796_769_780_000)])
        // `kimi fork` copies the parent's log, usage lines included, and marks where the copy ends.
        try write("cli/sessions/wd_app/session_fork/agents/main/wire.jsonl", [metadata, first, second, #"{"type":"forked","agentId":"main","time":1796769850884}"#, kimiWireLine(input: 700, time: 1_796_769_900_000)])
        try write("cli/sessions/wd_app/session_parent/logs/debug.jsonl", [kimiWireLine(input: 999, time: 1_796_769_999_000)])
        try write("desktop/daimon/runtime/kimi-code/home/sessions/wd_b/session_d/agents/main/wire.jsonl", [kimiWireLine(model: "k3-agent", input: 10, time: 1_796_770_000_000)])
        let adapter = LocalJSONLUsageAdapter(tool: .kimiCode, displayName: "Kimi Code", defaultGlobPatterns: [dir.path + "/cli/sessions/**/wire.jsonl", dir.path + "/desktop/daimon/runtime/kimi-code/home/sessions/**/wire.jsonl"], parser: KimiCodeUsage.parseWireLine)
        let records = try await adapter.refresh(source: UsageSource(tool: .kimiCode, name: "Kimi", accountId: "a", apiKeyIdentity: "k"), pricing: [], cursorStore: nil, fullScan: true)
        try expect(records.count == 7 && Set(records.map(\.dedupeKey)).count == 5, "five requests: a fork's copies are its parent's records again (got \(records.count) / \(Set(records.map(\.dedupeKey)).count))")
        try expect(!records.contains { $0.inputTokens == 999 }, "only the agents' wire.jsonl logs are read")
        try expect(records.filter { $0.apiKeyHash == "kimi-desktop" }.count == 1 && records.contains { $0.model == "k3-agent" }, "the desktop app's sessions are read too")
        try expect(records.contains { $0.accountId == "session_parent" && $0.inputTokens == 50 }, "subagents' logs are read")
        try expect(AdapterRegistry().adapter(for: .kimiCode) is LocalJSONLUsageAdapter, "the adapter is registered")
    }

    // MARK: - MiniMax Code

    static func miniMaxParserReadsUsageRows() throws {
        func row(model: String? = "MiniMax-M4", cost: Double? = nil) -> MiniMaxCodeUsageAdapter.Row {
            MiniMaxCodeUsageAdapter.Row(sessionId: "sess-1", agentName: "bunny", turnId: "turn-1", model: model, timestampMilliseconds: 1_796_800_000_123, input: 1_000, output: 200, reasoning: 50, cacheRead: 3_000, cacheWrite: 400, costUSD: cost)
        }
        guard let record = MiniMaxCodeUsageAdapter.parse(row(), rawSource: "/x/runtime-state.sqlite:local_runtime_token_usage", pricing: UsageStore.defaultPricing()) else { throw TestFailure("a usage row must parse") }
        try expect(record.source == .miniMaxCode && record.model == "MiniMax-M4" && record.accountId == "sess-1" && record.apiKeyHash == "bunny", "tool, model, session and agent")
        try expect(record.inputTokens == 1_000 && record.outputTokens == 250 && record.cacheTokens == 3_400 && record.cacheCreationTokens == 400 && record.totalTokens == 4_650, "reasoning counts as output; cache reads and writes are cache")
        try expect(record.timestamp.timeIntervalSince1970 == 1_796_800_000.123, "ts is in milliseconds")
        try expect(record.dedupeKey == "MiniMaxCode::request::sess-1|turn-1|1796800000123|1000|200|50|3000|400", "keyed by the row's content, not its row id")
        // A Token Plan row carries no cost: estimated at MiniMax-M4's 0.8 / 3.1 / 0.05.
        try expect(abs(NSDecimalNumber(decimal: record.estimatedCost).doubleValue - (1_000 * 0.8 + 250 * 3.1 + 3_400 * 0.05) / 1_000_000) < 1e-12, "a row without a cost is estimated")
        try expect(MiniMaxCodeUsageAdapter.parse(row(cost: 0.0123), rawSource: "r", pricing: [])?.estimatedCost == Decimal(0.0123), "the runtime's own cost is kept when it has one")
        try expect(MiniMaxCodeUsageAdapter.parse(row(model: "minimax/MiniMax-M3"), rawSource: "r", pricing: [])?.model == "MiniMax-M3", "a provider prefix is dropped")
        try expect(MiniMaxCodeUsageAdapter.parse(row(model: nil), rawSource: "r", pricing: [])?.model == "minimax", "no model at all")
        let empty = MiniMaxCodeUsageAdapter.Row(sessionId: "s", agentName: nil, turnId: nil, model: nil, timestampMilliseconds: 1, input: 0, output: 0, reasoning: 0, cacheRead: 0, cacheWrite: 0, costUSD: nil)
        try expect(MiniMaxCodeUsageAdapter.parse(empty, rawSource: "r", pricing: []) == nil, "an all-zero row is skipped")
    }

    static func miniMaxAdapterReadsRuntimeDatabaseIncrementally() async throws {
        let dir = try makeTempDirectory("minimax")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dataDir = dir.appendingPathComponent(".minimax")
        let sqliteDir = dataDir.appendingPathComponent("v2/sqlite")
        try FileManager.default.createDirectory(at: sqliteDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".minimax-code"), withIntermediateDirectories: true)
        let link = dir.appendingPathComponent(".mavis").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: dataDir.path)
        let path = sqliteDir.appendingPathComponent("runtime-state.sqlite").path
        let base: Int64 = 1_796_800_000_000
        func insert(_ ts: Int64, input: Int) throws {
            let db = try SQLiteTestDB(path: path)
            try db.exec("""
            CREATE TABLE IF NOT EXISTS local_runtime_token_usage (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, agent_name TEXT NOT NULL, framework_type TEXT NOT NULL, turn_id TEXT, model TEXT, ts INTEGER NOT NULL, input_tokens INTEGER NOT NULL, output_tokens INTEGER NOT NULL, reasoning_tokens INTEGER NOT NULL, cache_read_tokens INTEGER NOT NULL, cache_write_tokens INTEGER NOT NULL, cost_usd REAL, raw TEXT);
            INSERT INTO local_runtime_token_usage (session_id, agent_name, framework_type, turn_id, model, ts, input_tokens, output_tokens, reasoning_tokens, cache_read_tokens, cache_write_tokens, cost_usd, raw)
            VALUES ('s1', 'bunny', 'pi-agent', 't-\(ts)', 'MiniMax-M3', \(ts), \(input), 10, 0, 100, 0, 0, '{}');
            """)
        }
        try insert(base, input: 1)
        try insert(base + 48 * 3_600_000, input: 2)
        let roots = MiniMaxCodeUsageAdapter.defaultRoots(environment: [:], home: dir.path)
        try expect(roots.map { ($0 as NSString).lastPathComponent } == [".minimax", ".minimax-code"], "the data directories are found, got \(roots)")
        try expect(MiniMaxCodeUsageAdapter.defaultRoots(environment: ["MINIMAX_DATA_DIR": "/tmp/mm"], home: dir.path).first == "/tmp/mm", "MINIMAX_DATA_DIR comes first")
        try expect(MiniMaxCodeUsageAdapter.discoverDatabases(roots: roots + [link]) == [path], "one database, however it is reached")
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let adapter = MiniMaxCodeUsageAdapter(defaultRoots: [dataDir.path, link])
        let source = UsageSource(tool: .miniMaxCode, name: "MiniMax", accountId: "a", apiKeyIdentity: "k")
        let first = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(first.map(\.inputTokens) == [1, 2], "the first pass reads every row once, got \(first.map(\.inputTokens))")
        try insert(base + 49 * 3_600_000, input: 3)
        let second = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(second.map(\.inputTokens) == [2, 3], "a later pass reads what is new, plus a day back, got \(second.map(\.inputTokens))")
        try expect(second.first?.dedupeKey == first.last?.dedupeKey, "a row read again keeps its key")
        let none = try await MiniMaxCodeUsageAdapter(defaultRoots: [dir.appendingPathComponent("nothing").path]).refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(none.isEmpty, "no database, no records")
    }

    static func newToolsArePricedForUpgradingUsers() throws {
        let olderTools = Set(ToolKind.allCases.filter { $0 != .miniMaxCode && $0 != .kimiCode }.map(\.rawValue)).union(["QoderCN"])
        let seeded = UsageStore.defaultPricingForNewlySeenTools(knownTools: olderTools)
        try expect(Set(seeded.map(\.tool)) == [.miniMaxCode, .kimiCode], "an upgrade seeds the two new tools' rows")
        try expect(seeded.contains { $0.model == "MiniMax-M4" } && seeded.contains { $0.model == "k3" } && seeded.contains { $0.model == "k3-agent" }, "their models are priced")
        try expect(!UsageStore.defaultPricing().contains { $0.id.hasPrefix("QoderCN::") }, "the merged tool has no default rows")
        let kimi = UsageRecord(source: .kimiCode, accountId: "a", apiKeyHash: "k", model: "kimi-for-coding", timestamp: Date(), inputTokens: 1_000_000, outputTokens: 1_000_000, cacheTokens: 0, rawSource: "r")
        try expect(abs(NSDecimalNumber(decimal: PricingEngine.estimate(record: kimi, pricing: UsageStore.defaultPricing())).doubleValue - 4.95) < 1e-9, "kimi-for-coding is priced as kimi-k2.7-code")
        try expect(AdapterRegistry().adapter(for: .miniMaxCode) is MiniMaxCodeUsageAdapter, "the MiniMax adapter is registered")
    }

    // MARK: - Pi

    static func piAssistantLine(model: String = "claude-opus-5-5", provider: String = "anthropic", input: Int, output: Int = 120, cacheRead: Int = 3_000, cacheWrite: Int = 0, cost: String = "0", time: Int) -> String {
        #"{"type":"message","id":"a1b2c3d4","parentId":"9f8e7d6c","timestamp":"2026-12-12T10:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Done."}],"api":"anthropic-messages","provider":"\#(provider)","model":"\#(model)","usage":{"input":\#(input),"output":\#(output),"cacheRead":\#(cacheRead),"cacheWrite":\#(cacheWrite),"totalTokens":\#(input + output + cacheRead + cacheWrite),"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":\#(cost)}},"stopReason":"stop","timestamp":\#(time)}}"#
    }

    static func piParserReadsSessionEntries() throws {
        let path = "/Users/x/.pi/agent/sessions/--Users-x-app--/2026-12-12T10-00-00-000Z_0b8f6d2e-1c3a-4e5f-9a7b-2c4d6e8f0a1b.jsonl"
        var context = LocalJSONLUsageAdapter.LineContext()
        func parse(_ line: String) -> UsageRecord? { PiUsage.parseLine(line, filePath: path, pricing: UsageStore.defaultPricing(), context: &context) }
        func cost(_ record: UsageRecord?) -> Double { NSDecimalNumber(decimal: record?.estimatedCost ?? -1).doubleValue }

        guard let reply = parse(piAssistantLine(input: 634, cacheWrite: 12, cost: "0.0123", time: 1_797_069_900_550)) else { throw TestFailure("an assistant reply must parse") }
        try expect(reply.source == .pi && reply.model == "claude-opus-5-5" && reply.apiKeyHash == "anthropic" && reply.accountId == "0b8f6d2e-1c3a-4e5f-9a7b-2c4d6e8f0a1b", "tool, model, provider and session")
        try expect(reply.inputTokens == 634 && reply.outputTokens == 120 && reply.cacheTokens == 3_012 && reply.cacheCreationTokens == 12 && reply.totalTokens == 3_766, "uncached input, output and both cache counts")
        try expect(reply.timestamp.timeIntervalSince1970 == 1_797_069_900.55, "the message's own time, in milliseconds")
        try expect(reply.dedupeKey == "Pi::request::assistant|anthropic|claude-opus-5-5|1797069900550|634|120|3000|12", "keyed by content, not by session, path or entry id, got \(reply.dedupeKey)")
        try expect(reply.estimatedCost == Decimal(0.0123), "Pi's own cost is kept")
        try expect(PiUsage.sessionModel(context).model == "claude-opus-5-5", "a reply sets the session's model")
        // No cost from Pi: estimated at claude-opus-5-5's 4 / 20 / 0.2.
        try expect(abs(cost(parse(piAssistantLine(input: 1_000, time: 1_797_069_901_000))) - (1_000 * 4 + 120 * 20 + 3_000 * 0.2) / 1_000_000) < 1e-12, "a reply without a cost is estimated")

        try expect(parse(#"{"type":"model_change","id":"e5f6a7b8","parentId":"a1b2c3d4","timestamp":"2026-12-12T10:05:30.000Z","provider":"openai","modelId":"gpt-6.2-sol"}"#) == nil && PiUsage.sessionModel(context).model == "gpt-6.2-sol", "a model change sets the session's model")
        let compactionLine = #"{"type":"compaction","id":"f6a7b8c9","parentId":"e5f6a7b8","timestamp":"2026-12-12T10:06:00.250Z","summary":"The user asked for X.","firstKeptEntryId":"c3d4e5f6","tokensBefore":50000,"usage":{"input":40000,"output":900,"cacheRead":0,"cacheWrite":0,"totalTokens":40900,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0}}}"#
        guard let compaction = parse(compactionLine) else { throw TestFailure("a compaction with usage must parse") }
        try expect(compaction.model == "gpt-6.2-sol" && compaction.apiKeyHash == "openai" && compaction.timestamp.timeIntervalSince1970 == 1_797_069_960.25, "a summary is the session's provider's and model's, at the entry's time")
        try expect(compaction.dedupeKey == "Pi::request::compaction|1797069960250|40000|900|0|0", "a summary's key leaves out the carried model, got \(compaction.dedupeKey)")
        try expect(abs(cost(compaction) - (40_000 * 2 + 900 * 10) / 1_000_000) < 1e-12, "priced as gpt-6.2-sol")
        var fresh = LocalJSONLUsageAdapter.LineContext()
        let unknown = PiUsage.parseLine(compactionLine, filePath: path, pricing: [], context: &fresh)
        try expect(unknown?.model == "pi" && unknown?.apiKeyHash == "local-pi" && unknown?.dedupeKey == compaction.dedupeKey, "with no model known it is \"pi\", under the same key")
        try expect(parse(#"{"type":"branch_summary","id":"a0b1c2d3","parentId":"f6a7b8c9","timestamp":"2026-12-12T10:07:00.000Z","fromId":"b2c3d4e5","summary":"Tried A.","usage":{"input":1200,"output":80,"cacheRead":0,"cacheWrite":0,"totalTokens":1280,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0.002}}}"#)?.dedupeKey == "Pi::request::branch_summary|1797070020000|1200|80|0|0", "a branch summary counts")
        try expect(parse(#"{"type":"branch_summary","id":"a0b1c2d4","parentId":"f6a7b8c9","timestamp":"2026-12-12T10:07:00.000Z","fromId":"b2c3d4e5","summary":"Tried B."}"#) == nil, "a summary without usage adds nothing")

        guard let warm = parse(#"{"type":"usage","id":"b1c2d3e4","parentId":"a0b1c2d3","timestamp":"2026-12-12T10:08:30.125Z","kind":"cache_warm","provider":"anthropic","model":"claude-sonnet-5-5","usage":{"input":0,"output":0,"cacheRead":50000,"cacheWrite":0,"totalTokens":50000,"cost":{"input":0,"output":0,"cacheRead":0.015,"cacheWrite":0,"total":0.015}}}"#) else { throw TestFailure("a usage entry must parse") }
        try expect(warm.model == "claude-sonnet-5-5" && warm.cacheTokens == 50_000 && warm.estimatedCost == Decimal(0.015), "usage entries name their own model and cost")
        try expect(warm.dedupeKey == "Pi::request::usage|cache_warm|anthropic|claude-sonnet-5-5|1797070110125|0|0|50000|0", "a usage entry is keyed by kind and content, got \(warm.dedupeKey)")
        try expect(PiUsage.sessionModel(context).model == "gpt-6.2-sol", "a usage entry doesn't change the session's model")

        let tool = parse(#"{"type":"message","id":"c2d3e4f5","parentId":"b1c2d3e4","timestamp":"2026-12-12T10:09:00.000Z","message":{"role":"toolResult","toolCallId":"call_7","toolName":"codemode","content":[{"type":"text","text":"Script completed"}],"usage":{"input":300,"output":40,"cacheRead":0,"cacheWrite":0,"totalTokens":340,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0.0009}},"isError":false,"timestamp":1797070140000}}"#)
        try expect(tool?.model == "pi" && tool?.dedupeKey == "Pi::request::tool|call_7|1797070140000|300|40|0|0" && tool?.estimatedCost == Decimal(0.0009), "a tool's own model calls count under \"pi\"")

        try expect(parse(#"{"type":"session","version":3,"id":"0b8f6d2e-1c3a-4e5f-9a7b-2c4d6e8f0a1b","timestamp":"2026-12-12T10:00:00.000Z","cwd":"/Users/x/app"}"#) == nil, "the header adds nothing")
        try expect(parse(#"{"type":"message","id":"d3e4f5a6","parentId":"c2d3e4f5","timestamp":"2026-12-12T10:10:00.000Z","message":{"role":"user","content":"What does \"usage\": mean?","timestamp":1797070200000}}"#) == nil, "a user message adds nothing")
        try expect(parse(#"{"type":"message","id":"d3e4f5a7","parentId":"c2d3e4f5","timestamp":"2026-12-12T10:10:00.000Z","message":{"role":"toolResult","toolCallId":"call_8","toolName":"bash","content":[{"type":"text","text":"ok"}],"isError":false,"timestamp":1797070200000}}"#) == nil, "a tool result without usage adds nothing")
        try expect(parse(piAssistantLine(input: 0, output: 0, cacheRead: 0, time: 1_797_070_260_000)) == nil && PiUsage.sessionModel(context).model == "claude-opus-5-5", "an all-zero reply (aborted before usage) is skipped, but its model is the session's now")
        let anonymous = parse(#"{"type":"message","id":"e4f5a6b7","parentId":"d3e4f5a6","timestamp":"2026-12-12T10:11:00.000Z","message":{"role":"assistant","content":[],"usage":{"input":5,"output":1,"cacheRead":0,"cacheWrite":0,"totalTokens":6,"cost":{"total":0}},"stopReason":"error","timestamp":1797070260000}}"#)
        try expect(anonymous?.model == "pi" && anonymous?.apiKeyHash == "local-pi" && PiUsage.sessionModel(context).model == "claude-opus-5-5", "a reply without a model is \"pi\" and keeps the session's model")
        try expect(PiUsage.sessionId(of: "/s/--x--/2026-12-12T10-00-00-000Z_abc.jsonl") == "abc" && PiUsage.sessionId(of: "/s/custom.jsonl") == "custom", "the session id comes from the file name")

        // Lines that pass the cheap gate but carry no usage of their own.
        try expect(parse(#"{"type":"message","id":"f5a6b7c8","parentId":"e4f5a6b7","timestamp":"2026-12-12T10:12:00.000Z","message":{"role":"toolResult","toolCallId":"call_9","toolName":"subagent","content":[{"type":"text","text":"done"}],"details":{"results":[{"agent":"scout","usage":{"input":800,"output":60,"cacheRead":0,"cacheWrite":0}}]},"isError":false,"timestamp":1797070320000}}"#) == nil, "usage inside a tool's details isn't the tool result's own")
        try expect(parse(#"{"type":"custom","customType":"stats","id":"a6b7c8d9","parentId":"f5a6b7c8","timestamp":"2026-12-12T10:12:30.000Z","data":{"usage":{"input":5,"output":1}}}"#) == nil && PiUsage.sessionModel(context).model == "claude-opus-5-5", "an extension's custom entry adds nothing and changes no model")
        // A v1 entry (no id or parentId) is the same request after Pi's migration gives it ids.
        let migrated = piAssistantLine(input: 634, cacheWrite: 12, cost: "0.0123", time: 1_797_069_900_550).replacingOccurrences(of: #""id":"a1b2c3d4","parentId":"9f8e7d6c","#, with: "")
        try expect(parse(migrated)?.dedupeKey == reply.dedupeKey, "keys don't depend on entry ids")

        // Anthropic answered with an allowed fallback: Pi names and bills it in responseModel.
        let fallbackLine = piAssistantLine(model: "claude-fable-5", input: 2_000, cost: "0.05", time: 1_797_070_400_000).replacingOccurrences(of: #""model":"claude-fable-5","#, with: #""model":"claude-fable-5","responseModel":"claude-opus-5","#)
        let fallback = parse(fallbackLine)
        try expect(fallback?.model == "claude-opus-5" && fallback?.dedupeKey == "Pi::request::assistant|anthropic|claude-fable-5|1797070400000|2000|120|3000|0" && PiUsage.sessionModel(context).model == "claude-fable-5", "the record names the model that answered; the key and the session keep the requested one")
        let echoed = parse(piAssistantLine(model: "gpt-6.2-sol", provider: "openai", input: 50, time: 1_797_070_410_000).replacingOccurrences(of: #""api":"anthropic-messages""#, with: #""api":"openai-completions""#).replacingOccurrences(of: #""model":"gpt-6.2-sol","#, with: #""model":"gpt-6.2-sol","responseModel":"gpt-6.2-sol-2026-11-01","#))
        try expect(echoed?.model == "gpt-6.2-sol", "an OpenAI-style echo of the model isn't a different model")
        let responseOnly = parse(#"{"type":"message","timestamp":"2026-12-12T10:13:00.000Z","message":{"role":"assistant","content":[],"provider":"openai","responseModel":"gpt-6.2-sol","usage":{"input":10,"output":2,"cacheRead":0,"cacheWrite":0},"timestamp":1797070380000}}"#)
        try expect(responseOnly?.model == "gpt-6.2-sol" && responseOnly?.dedupeKey == "Pi::request::assistant|openai|gpt-6.2-sol|1797070380000|10|2|0|0" && PiUsage.sessionModel(context).model == "gpt-6.2-sol", "without a model, responseModel names it")

        // Times: a missing, boolean or absurd message time falls back to the entry's.
        for bad in ["", #","timestamp":true"#, #","timestamp":1e20"#] {
            let line = #"{"type":"message","timestamp":"2026-12-12T10:14:00.500Z","message":{"role":"assistant","content":[],"provider":"p","model":"m","usage":{"input":3,"output":1,"cacheRead":0,"cacheWrite":0}"# + bad + "}}"
            try expect(parse(line)?.timestamp.timeIntervalSince1970 == 1_797_070_440.5, "message time \(bad.isEmpty ? "missing" : bad) falls back to the entry's")
        }
        // Absurd token counts are a damaged line, never a crash.
        try expect(parse(#"{"type":"usage","timestamp":"2026-12-12T10:15:00.000Z","kind":"subagent","provider":"p","model":"m","usage":{"input":9223372036854775807,"output":1}}"#) == nil, "a count past 2^50 skips the line")
        try expect(parse(#"{"type":"usage","timestamp":"2026-12-12T10:15:00.000Z","kind":"subagent","provider":"p","model":"m","usage":{"input":1e19,"output":0}}"#) == nil, "a count past Int's range reads as 0")
        // Entries that don't name everything.
        let bare = parse(#"{"type":"usage","timestamp":"2026-12-12T10:16:00.000Z","usage":{"input":7,"output":3}}"#)
        try expect(bare?.model == "pi" && bare?.apiKeyHash == "local-pi" && bare?.dedupeKey == "Pi::request::usage||||1797070560000|7|3|0|0", "a usage entry without kind, provider or model")
        try expect(parse(#"{"type":"message","timestamp":"2026-12-12T10:17:00.000Z","message":{"role":"toolResult","content":[],"usage":{"input":4,"output":2},"timestamp":1797070620000}}"#)?.dedupeKey == "Pi::request::tool||1797070620000|4|2|0|0", "a tool result without a call id")
        // A local runtime costs nothing; a zero elsewhere is estimated.
        let local = parse(piAssistantLine(model: "qwen3-coder-30b-a3b", provider: "llama.cpp", input: 5_000, time: 1_797_070_700_000))
        try expect(local?.estimatedCost == 0 && parse(piAssistantLine(model: "qwen2.5-coder:7b", provider: "Ollama", input: 5_000, time: 1_797_070_701_000))?.estimatedCost == 0, "llama.cpp and Ollama keep Pi's $0")
        try expect(cost(parse(piAssistantLine(model: "qwen3-coder-30b-a3b", provider: "custom-gpu", input: 1_000_000, output: 0, cacheRead: 0, time: 1_797_070_702_000))) == 3, "another provider's zero is estimated (here at the fallback)")
        // A summary is made with the session's provider and model, so a local session's stays at $0.
        try expect(parse(#"{"type":"model_change","timestamp":"2026-12-12T10:18:00.000Z","provider":"llama.cpp","modelId":"qwen3-coder-30b-a3b"}"#) == nil && PiUsage.sessionModel(context).provider == "llama.cpp" && context.model == "llama.cpp\u{1F}qwen3-coder-30b-a3b", "the cursor's model keeps the provider too")
        let localSummary = parse(#"{"type":"compaction","timestamp":"2026-12-12T10:19:00.000Z","summary":"s","firstKeptEntryId":"x","tokensBefore":60000,"usage":{"input":50000,"output":800,"cacheRead":0,"cacheWrite":0,"cost":{"total":0}}}"#)
        try expect(localSummary?.model == "qwen3-coder-30b-a3b" && localSummary?.apiKeyHash == "llama.cpp" && localSummary?.estimatedCost == 0 && localSummary?.dedupeKey == "Pi::request::compaction|1797070740000|50000|800|0|0", "a local session's summary costs nothing")
    }

    static func piSessionDirectoriesFollowPiSettings() throws {
        let dir = try makeTempDirectory("pi-dirs")
        defer { try? FileManager.default.removeItem(at: dir) }
        let home = dir.path
        try expect(PiUsage.sessionDirectories(environment: [:], home: home) == [home + "/.pi/agent/sessions"], "the default session folder")
        try expect(PiUsage.defaultGlobPatterns(environment: [:], home: home) == [home + "/.pi/agent/sessions/**/*.jsonl"], "every session log below it")
        let custom = home + "/custom-agent"
        let moved = PiUsage.sessionDirectories(environment: ["PI_CODING_AGENT_SESSION_DIR": "~/pi-sessions", "PI_CODING_AGENT_DIR": custom], home: home)
        try expect(moved == [home + "/pi-sessions", custom + "/sessions", home + "/.pi/agent/sessions"], "the variables come first, and the default folder stays, got \(moved)")
        try expect(PiUsage.sessionDirectories(environment: ["PI_CODING_AGENT_SESSION_DIR": home + "/.pi/agent/sessions/"], home: home).count == 1, "a folder named twice is read once")
        try expect(PiUsage.sessionDirectories(environment: ["PI_CODING_AGENT_SESSION_DIR": "relative/sessions", "PI_CODING_AGENT_DIR": "agent"], home: home) == [home + "/.pi/agent/sessions"], "relative variables are skipped")
        let agent = dir.appendingPathComponent(".pi/agent")
        try FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
        let settings = agent.appendingPathComponent("settings.json")
        try #"{"theme":"dark","sessionDir":"~/archive/pi"}"#.write(to: settings, atomically: true, encoding: .utf8)
        try expect(PiUsage.sessionDirectories(environment: [:], home: home) == [home + "/archive/pi", home + "/.pi/agent/sessions"], "settings.json's sessionDir is read")
        try #"{"sessionDir":"local-sessions"}"#.write(to: settings, atomically: true, encoding: .utf8)
        try expect(PiUsage.sessionDirectories(environment: [:], home: home) == [home + "/.pi/agent/sessions"], "a relative sessionDir belongs to each project and is skipped")
        try #"{"sessionDir":"file:///Volumes/Shared/pi%20sessions"}"#.write(to: settings, atomically: true, encoding: .utf8)
        try expect(PiUsage.sessionDirectories(environment: [:], home: home) == ["/Volumes/Shared/pi sessions", home + "/.pi/agent/sessions"], "a file URL is read as its path")
        // The custom agent dir's own settings.json is read too, before its sessions folder.
        try FileManager.default.createDirectory(atPath: custom, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: settings)
        try #"{"sessionDir":"/srv/pi"}"#.write(toFile: custom + "/settings.json", atomically: true, encoding: .utf8)
        try expect(PiUsage.sessionDirectories(environment: ["PI_CODING_AGENT_DIR": custom], home: home) == ["/srv/pi", custom + "/sessions", home + "/.pi/agent/sessions"], "every agent dir's settings are read")
        // Pi lists project folders that are links; a recursive scan doesn't enter them.
        let sessions = agent.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions.appendingPathComponent("--Users-x-app--"), withIntermediateDirectories: true)
        let elsewhere = dir.appendingPathComponent("elsewhere/project")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: sessions.appendingPathComponent("--Users-x-linked--").path, withDestinationPath: elsewhere.path)
        try "{}\n".write(to: elsewhere.appendingPathComponent("2026-12-12T10-00-00-000Z_linked.jsonl"), atomically: true, encoding: .utf8)
        let globs = PiUsage.defaultGlobPatterns(environment: [:], home: home)
        try expect(globs == [sessions.path + "/**/*.jsonl", sessions.path + "/--Users-x-linked--/**/*.jsonl"], "a linked project folder gets its own glob, got \(globs)")
        try expect(FileDiscovery.expand(paths: globs) == [sessions.path + "/--Users-x-linked--/2026-12-12T10-00-00-000Z_linked.jsonl"], "and its sessions are found")
    }

    static func piAdapterCountsForksOnceAndResumesWithTheModel() async throws {
        let dir = try makeTempDirectory("pi")
        defer { try? FileManager.default.removeItem(at: dir) }
        let sessions = dir.appendingPathComponent("sessions")
        func url(_ relative: String) -> URL { sessions.appendingPathComponent(relative) }
        func write(_ relative: String, _ lines: [String]) throws {
            try FileManager.default.createDirectory(at: url(relative).deletingLastPathComponent(), withIntermediateDirectories: true)
            try (lines.joined(separator: "\n") + "\n").write(to: url(relative), atomically: true, encoding: .utf8)
        }
        let parentPath = "--Users-x-app--/2026-12-12T10-00-00-000Z_parent-0001.jsonl"
        let system = #"{"type":"message","id":"a0a0a0a0","parentId":null,"timestamp":"2026-12-12T10:00:00.000Z","message":{"role":"system","content":"","sections":{"preamble":"You are a coding agent."},"timestamp":1797069600000}}"#
        let user = #"{"type":"message","id":"b0b0b0b0","parentId":"a0a0a0a0","timestamp":"2026-12-12T10:00:01.000Z","message":{"role":"user","content":"Fix the bug.","timestamp":1797069601000}}"#
        let first = piAssistantLine(input: 900, time: 1_797_069_602_000)
        let second = piAssistantLine(model: "claude-sonnet-5-5", input: 400, time: 1_797_069_610_000)
        try write(parentPath, [#"{"type":"session","version":3,"id":"parent-0001","timestamp":"2026-12-12T10:00:00.000Z","cwd":"/Users/x/app"}"#, system, user, first, second])
        // `/fork` and `--fork` copy the parent's entries verbatim into a new session's file.
        try write("--Users-x-other--/2026-12-12T11-00-00-000Z_fork-0002.jsonl", [#"{"type":"session","version":3,"id":"fork-0002","timestamp":"2026-12-12T11:00:00.000Z","cwd":"/Users/x/other","parentSession":"/Users/x/.pi/agent/sessions/--Users-x-app--/2026-12-12T10-00-00-000Z_parent-0001.jsonl"}"#, system, user, first, second, piAssistantLine(input: 77, time: 1_797_073_200_000)])
        let adapter = LocalJSONLUsageAdapter(tool: .pi, displayName: "Pi", defaultGlobPatterns: [sessions.path + "/**/*.jsonl"], statefulParser: PiUsage.parseLine)
        let source = UsageSource(tool: .pi, name: "Pi", accountId: "a", apiKeyIdentity: "k")
        let all = try await adapter.refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(all.count == 5 && Set(all.map(\.dedupeKey)).count == 3, "three requests: a fork's copies are its parent's records again (got \(all.count) / \(Set(all.map(\.dedupeKey)).count))")
        try expect(Set(all.map(\.accountId)) == ["parent-0001", "fork-0002"], "each record names its session")

        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let initial = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(initial.count == 5, "the first incremental pass reads everything")
        let handle = try FileHandle(forWritingTo: url(parentPath))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((#"{"type":"compaction","id":"c0c0c0c0","parentId":"b2b2b2b2","timestamp":"2026-12-12T10:30:00.000Z","summary":"s","firstKeptEntryId":"b0b0b0b0","tokensBefore":90000,"usage":{"input":30000,"output":700,"cacheRead":0,"cacheWrite":0,"totalTokens":30700,"cost":{"total":0.08}}}"# + "\n").utf8))
        try handle.close()
        let resumed = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(resumed.count == 1 && resumed.first?.model == "claude-sonnet-5-5", "a later pass reads only the new summary, with the model the cursor carried (got \(resumed.map(\.model)))")
        try expect(AdapterRegistry().adapter(for: .pi) is LocalJSONLUsageAdapter, "the adapter is registered")
    }

    /// Forwards to a real store, and appends to a file once the adapter has taken the file's size:
    /// what a writer does while a scan is reading.
    final class AppendingCursorStore: UsageCursorStore, @unchecked Sendable {
        let base: PersistentUsageRepository
        var pending: (url: URL, text: String)?
        init(base: PersistentUsageRepository) { self.base = base }
        func refreshCursor(source: ToolKind, rawSource: String) -> Double? {
            if let (url, text) = pending, url.path == rawSource {
                pending = nil
                if let handle = try? FileHandle(forWritingTo: url) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: Data(text.utf8))
                    try? handle.close()
                }
            }
            return base.refreshCursor(source: source, rawSource: rawSource)
        }
        func setRefreshCursor(source: ToolKind, rawSource: String, position: Double) { base.setRefreshCursor(source: source, rawSource: rawSource, position: position) }
        func refreshCursorModel(source: ToolKind, rawSource: String) -> String? { base.refreshCursorModel(source: source, rawSource: rawSource) }
        func setRefreshCursor(source: ToolKind, rawSource: String, position: Double, model: String?) { base.setRefreshCursor(source: source, rawSource: rawSource, position: position, model: model) }
    }

    static func jsonlCursorStopsWhereReadingStopped() async throws {
        let dir = try makeTempDirectory("pi-cursor")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("sessions/--Users-x-app--/2026-12-12T10-00-00-000Z_s-0001.jsonl")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        func size() -> Int64 { (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? NSNumber)?.int64Value ?? -1 }
        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: log)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }
        let adapter = AdapterRegistry().adapter(for: .pi) as! LocalJSONLUsageAdapter
        let source = UsageSource(tool: .pi, name: "Pi", accountId: "a", apiKeyIdentity: "k", localLogPath: dir.path + "/sessions/**/*.jsonl")
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let header = #"{"type":"session","version":3,"id":"s-0001","timestamp":"2026-12-12T10:00:00.000Z","cwd":"/Users/x/app"}"#
        let first = piAssistantLine(input: 900, time: 1_797_069_602_000)
        let second = piAssistantLine(input: 450, time: 1_797_069_610_000)

        // A line still being written is left for the next pass, which reads it whole.
        try (header + "\n" + first + "\n" + second.prefix(80)).write(to: log, atomically: true, encoding: .utf8)
        let partial = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(partial.count == 1 && repo.refreshCursor(source: .pi, rawSource: log.path) == Double(size() - 80), "the cursor stops before an unfinished line (got \(partial.count), \(String(describing: repo.refreshCursor(source: .pi, rawSource: log.path))))")
        try append(String(second.dropFirst(80)) + "\n")
        let finished = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(finished.map(\.inputTokens) == [450] && repo.refreshCursor(source: .pi, rawSource: log.path) == Double(size()), "the finished line is read once")

        // Lines appended while the file is read: the cursor and its model describe the same byte.
        let store = AppendingCursorStore(base: repo)
        store.pending = (log, #"{"type":"compaction","id":"c1","parentId":"b1","timestamp":"2026-12-12T10:20:00.000Z","summary":"s","firstKeptEntryId":"a1","tokensBefore":50000,"usage":{"input":40000,"output":900,"cacheRead":0,"cacheWrite":0,"cost":{"total":0}}}"# + "\n" + #"{"type":"model_change","id":"d1","parentId":"c1","timestamp":"2026-12-12T10:21:00.000Z","provider":"openai","modelId":"gpt-6.2-sol"}"# + "\n")
        let during = try await adapter.refresh(source: source, pricing: [], cursorStore: store, fullScan: false)
        try expect(during.map(\.model) == ["claude-opus-5-5"] && repo.refreshCursor(source: .pi, rawSource: log.path) == Double(size()) && repo.refreshCursorModel(source: .pi, rawSource: log.path) == "openai\u{1F}gpt-6.2-sol", "lines appended during a read are read, and the cursor is past them")
        let after = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(after.isEmpty, "the summary isn't read again with a later model (got \(after.map(\.model)))")

        // Pi's format migration rewrites a session in place and can make it shorter.
        let hook = #"{"type":"message","id":"h1","parentId":"d1","timestamp":"2026-12-12T10:22:00.000Z","message":{"role":"hookMessage","content":"x","display":true,"timestamp":1797070920000}}"#
        try append(String(repeating: hook + "\n", count: 30))
        _ = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        let migrated = try String(contentsOf: log, encoding: .utf8).replacingOccurrences(of: #""role":"hookMessage""#, with: #""role":"custom""#)
        try migrated.write(to: log, atomically: false, encoding: .utf8)
        try append(piAssistantLine(input: 21, time: 1_797_071_000_000) + "\n")
        let rewritten = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(rewritten.contains { $0.inputTokens == 21 } && rewritten.count == 4, "a rewritten file is read again from the start (got \(rewritten.map(\.inputTokens)))")
        // Shorter than the old cursor even with the new line: read again too.
        _ = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try (header + "\n" + piAssistantLine(input: 33, time: 1_797_071_100_000) + "\n").write(to: log, atomically: false, encoding: .utf8)
        let shrunk = try await adapter.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(shrunk.map(\.inputTokens) == [33], "a file shorter than its cursor is read again (got \(shrunk.map(\.inputTokens)))")
    }

    static func piIsPricedForUpgradingUsers() throws {
        let known = Set(ToolKind.allCases.filter { $0 != .pi }.map(\.rawValue)).union(["QoderCN"])
        let seeded = UsageStore.defaultPricingForNewlySeenTools(knownTools: known)
        try expect(!seeded.isEmpty && Set(seeded.map(\.tool)) == [.pi] && seeded.contains { $0.model == "claude-opus-5.5" }, "an upgrade seeds Pi's rows")
        let defaults = UsageStore.defaultPricing()
        for row in defaults where row.tool == .pi {
            try expect(!defaults.contains { $0.tool != .pi && $0.model == row.model }, "\(row.model) is priced by another tool's row already, so Pi's row would never be merged")
        }
        let record = UsageRecord(source: .pi, accountId: "a", apiKeyHash: "openai", model: "gpt-6.2-sol", timestamp: Date(), inputTokens: 1_000_000, outputTokens: 1_000_000, cacheTokens: 0, rawSource: "r")
        try expect(PricingEngine.estimate(record: record, pricing: defaults) == 12, "a model another tool prices is priced by that row")
    }

    // MARK: - Strix

    /// One `llm_request` line as Strix's request log writes it (`%(levelname)-7s`, then a space).
    static func strixLine(time: String = "2026-12-18 09:15:42.250", level: String = "DEBUG", run: String = "example-com_1a2b", route: String = "openai", provider: String = "openai", upstream: String? = "-", model: String = "openai/gpt-6.1-sol", outcome: String = "success", requestId: String = "req_0001", input: String = "60000", output: String = "250", cached: String = "4000", cost: String = "-", agent: String = "a1b2c3d4", attempt: String = "0", tail: String = "") -> String {
        let paddedLevel = level.padding(toLength: max(7, level.count), withPad: " ", startingAt: 0)
        let upstreamFields = upstream.map { "upstream=\($0) upstream_error=- " } ?? ""
        return "\(time) \(paddedLevel) \(run) - strix.llm.request_log: llm_request route=\(route) provider=\(provider) \(upstreamFields)model=\(model) host=api.example.com outcome=\(outcome) status=200 request_id=\(requestId) response_id=- stream=1 duration_ms=5000 ttft_ms=4000 req_bytes=240000 res_bytes=2000 finish=- in=\(input) out=\(output) cached=\(cached) cost=\(cost) agent=\(agent) attempt=\(attempt)\(tail)"
    }

    static func strixParserReadsRequestLines() throws {
        let path = "/Users/x/work/strix_runs/example-com_1a2b/strix.log"
        let pricing = UsageStore.defaultPricing()
        func parse(_ line: String, zone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!) -> UsageRecord? {
            StrixUsage.parseLogLine(line, filePath: path, pricing: pricing, timeZone: zone)
        }
        guard let record = parse(strixLine()) else { throw TestFailure("a request line must parse") }
        try expect(record.source == .strix && record.model == "gpt-6.1-sol" && record.apiKeyHash == "openai" && record.accountId == "example-com_1a2b", "tool, model without LiteLLM's provider, provider and run")
        try expect(record.inputTokens == 56_000 && record.cacheTokens == 4_000 && record.cacheCreationTokens == 0 && record.outputTokens == 250 && record.totalTokens == 60_250, "the cached part of the prompt is cache")
        try expect(record.timestamp.timeIntervalSince1970 == 1_797_556_542.25, "local time to the millisecond (got \(record.timestamp.timeIntervalSince1970))")
        try expect(record.dedupeKey == "Strix::request::example-com_1a2b|a1b2c3d4|2026-12-18 09:15:42.250|openai/gpt-6.1-sol|60000|250|4000|0|req_0001", "keyed by the line's content, not the path (got \(record.dedupeKey))")
        // gpt-6.1-sol: 2 / 10 / 0.1 per million; the native OpenAI route reports no cost.
        try expect(abs(NSDecimalNumber(decimal: record.estimatedCost).doubleValue - (56_000 * 2 + 250 * 10 + 4_000 * 0.1) / 1_000_000) < 1e-12, "estimated without a cost")
        try expect(parse(strixLine(), zone: TimeZone(identifier: "UTC")!)?.dedupeKey == record.dedupeKey, "the key doesn't depend on the time zone")
        try expect(parse(strixLine() + "\r")?.dedupeKey == record.dedupeKey, "a line written on Windows")

        // LiteLLM's route: its cost is kept; an upstream name may hold spaces.
        let routed = parse(strixLine(route: "litellm", provider: "openrouter", upstream: "Google AI Studio", model: "openrouter/z-ai/glm-5.3", cost: "0.012345"))
        try expect(routed?.model == "glm-5.3" && routed?.apiKeyHash == "openrouter" && routed?.estimatedCost == Decimal(string: "0.012345") && routed?.inputTokens == 56_000, "a routed request keeps LiteLLM's cost")
        try expect(parse(strixLine(upstream: nil))?.dedupeKey == record.dedupeKey, "Strix 1.7.0's lines have no upstream")
        try expect(parse(strixLine(cached: "4000 cache_write=50"))?.cacheTokens == 4_000, "a key a later version adds doesn't break the line")
        try expect(parse(strixLine(provider: "ollama", model: "ollama/llama4", cost: "0.000000"))?.estimatedCost == 0 && parse(strixLine(provider: "ollama", model: "ollama/llama4"))?.estimatedCost == 0, "a local runtime costs nothing")
        try expect(parse(strixLine(model: "openai/unknown-model-x", cost: "0.000000"))?.estimatedCost == Decimal(string: "0.17295"), "a zero cost from elsewhere is estimated, here at the fallback's 3 / 15 / 0.3")
        try expect(parse(strixLine(input: "100", cached: "150"))?.cacheTokens == 100 && parse(strixLine(input: "100", cached: "150"))?.inputTokens == 0, "no more cache than prompt")
        try expect(parse(strixLine(cached: "-"))?.cacheTokens == 0, "a provider that reports no cache")
        try expect(parse(strixLine(run: "-"))?.accountId == "example-com_1a2b", "without a run in the line, the run folder names it")

        // Lines that aren't a request's usage.
        try expect(parse(strixLine(level: "WARNING", outcome: "error", input: "-", output: "-", cached: "-", tail: " error=RateLimitError: limit reached in=5 out=6")) == nil, "a failed attempt has no tokens")
        try expect(parse(String(strixLine().dropLast(" attempt=0".count))) == nil, "a line cut short")
        try expect(parse(strixLine(input: "0", output: "0", cached: "0")) == nil, "an empty request")
        try expect(parse("2026-12-18 09:20:00.000 DEBUG   example-com_1a2b - strix.tools.terminal: output: " + strixLine()) == nil, "a request line quoted in another message")
        try expect(parse("2026-12-18 09:15:40.000 INFO    example-com_1a2b - strix.core.runner: LLM model resolved: openai/gpt-6.1-sol") == nil, "another log line")
        try expect(StrixUsage.modelName("openai/zai-org/glm-5.3") == "glm-5.3" && StrixUsage.modelName("deepseek-flash") == "deepseek-flash" && StrixUsage.modelName("") == "strix", "LiteLLM's provider path is dropped")
        try expect(StrixUsage.runsFolders(fromSpotlightPaths: ["/b/strix_runs/r_1/strix.log", "/a/strix_runs", "/c/other/r_2/strix.log", "/b/strix_runs"]) == ["/a/strix_runs", "/b/strix_runs"], "Spotlight's folders and the runs folders of its logs")
    }

    static func strixAdapterFindsRunsAndReadsOnlyFinishedLines() async throws {
        let dir = try makeTempDirectory("strix")
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ relative: String, _ lines: [String]) throws {
            let url = dir.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try lines.map { $0 + "\n" }.joined().write(to: url, atomically: true, encoding: .utf8)
        }
        let start = "2026-12-18 09:15:00.000 INFO    example-com_1a2b - strix.core.runner: Starting Strix scan example-com_1a2b"
        let first = strixLine(time: "2026-12-18 09:15:42.250")
        let second = strixLine(time: "2026-12-18 09:15:50.500", requestId: "req_0002", input: "61000", cached: "60000")
        try write("app/strix_runs/example-com_1a2b/strix.log", [start, first, strixLine(level: "WARNING", outcome: "error", input: "-", output: "-", cached: "-", attempt: "1", tail: " error=Timeout: stream idle"), second])
        try write("app/strix_runs/example-com_1a2b/run.json", [#"{"run_name":"example-com_1a2b"}"#])
        try write("api/strix_runs/api_3c4d/strix.log", [strixLine(time: "2026-12-18 10:00:00.000", run: "api_3c4d", requestId: "req_0003", agent: "e5f6a7b8")])
        // A run folder copied somewhere else holds the same requests.
        try write("backup/strix_runs/example-com_1a2b/strix.log", [start, first, second])
        try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("link").path, withDestinationPath: dir.appendingPathComponent("app/strix_runs").path)

        let folders = ["app/strix_runs", "link", "api/strix_runs", "backup/strix_runs", "missing/strix_runs"].map { dir.appendingPathComponent($0).path }
        let logs = StrixUsage.logs(inRunsFolders: folders)
        try expect(logs == ["app/strix_runs/example-com_1a2b", "api/strix_runs/api_3c4d", "backup/strix_runs/example-com_1a2b"].map { dir.appendingPathComponent($0).appendingPathComponent("strix.log").path }, "each run's log, a linked folder once (got \(logs))")
        let adapter = StrixUsageAdapter(discoverLogs: { logs })
        let source = UsageSource(tool: .strix, name: "Strix", accountId: "a", apiKeyIdentity: "k")
        let all = try await adapter.refresh(source: source, pricing: [], cursorStore: nil, fullScan: true)
        try expect(all.count == 5 && Set(all.map(\.dedupeKey)).count == 3, "three requests: the copy's are the same records (got \(all.count) / \(Set(all.map(\.dedupeKey)).count))")
        try expect(Set(all.map(\.accountId)) == ["example-com_1a2b", "api_3c4d"], "each record names its run")

        var byHand = source
        byHand.localLogPath = dir.appendingPathComponent("api").path
        let named = try await adapter.refresh(source: byHand, pricing: [], cursorStore: nil, fullScan: true)
        try expect(named.map(\.accountId) == ["api_3c4d"], "a log path set by hand: the logs below that folder")

        // Incremental: a line is read once its newline is written, even if it would parse before.
        let repo = PersistentUsageRepository(dbURL: dir.appendingPathComponent("usage.sqlite"))
        let log = dir.appendingPathComponent("api/strix_runs/api_3c4d/strix.log")
        let one = StrixUsageAdapter(discoverLogs: { [log.path] })
        let initial = try await one.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(initial.count == 1, "the first pass reads the log")
        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: log)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }
        let next = strixLine(time: "2026-12-18 10:00:30.000", run: "api_3c4d", requestId: "req_0004", attempt: "12")
        try append(String(next.dropLast(1)))
        let cut = try await one.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(cut.isEmpty, "a line without its newline waits, though `attempt=1` would parse (got \(cut.count))")
        try append("2\n")
        let finished = try await one.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(finished.count == 1 && finished.first?.dedupeKey.contains("|12|req_0004") == true, "the finished line is read whole")
        let again = try await one.refresh(source: source, pricing: [], cursorStore: repo, fullScan: false)
        try expect(again.isEmpty, "and only once")
        try expect(AdapterRegistry().adapter(for: .strix) is StrixUsageAdapter, "the adapter is registered")
    }

    // MARK: - Model names

    static func modelDisplayNamesAreUnified() throws {
        let display = ModelName.display
        try expect(display("moonshotai/kimi-k2.6") == "kimi-k2.6", "a provider prefix is dropped")
        try expect(display("anthropic/claude-opus-4.7") == "claude-opus-4-7" && display("claude-opus-4-7") == "claude-opus-4-7", "Claude reads as its Anthropic id")
        try expect(display("claude-haiku-4-5-20251001") == "claude-haiku-4-5", "a Claude snapshot date is dropped")
        try expect(display("Kimi-K2.7-Code") == "kimi-k2.7-code" && display("DeepSeek-V4-Pro") == "deepseek-v4-pro", "product names read like API ids")
        try expect(display("gpt-5.5") == "gpt-5.5" && display("deepseek-v4.1-flash-1017") == "deepseek-v4.1-flash-1017" && display("") == "", "other names are kept")
        try expect(display("k3d1-agent") == "k3.1" && display("k2d8-preview") == "k2.8-preview" && display("k3-agent") == "k3", "Kimi desktop aliases read as the model's version")
        try expect(display("kimi-code/k3d1-agent") == "k3.1" && display("k4d2-agent") == "k4.2" && display("k3d5-preview-agent") == "k3.5-preview" && display("kimi-k3d1") == "kimi-k3.1" && display("k10d0") == "k10.0", "the Kimi alias scheme is decoded for any version")
        try expect(display("k3") == "k3" && display("k3-256k") == "k3-256k" && display("k3.1-pro") == "k3.1-pro" && display("kimi-for-coding") == "kimi-for-coding" && display("kimi-k2-instruct") == "kimi-k2-instruct" && display("k8s-model") == "k8s-model" && display("kd1") == "kd1" && display("k3d") == "k3d", "other names starting with k are kept")
        let now = Date()
        func record(_ tool: ToolKind, _ model: String) -> UsageRecord {
            UsageRecord(source: tool, accountId: "a", apiKeyHash: "k", model: model, timestamp: now, inputTokens: 10, outputTokens: 0, cacheTokens: 0, rawSource: "r-\(tool.rawValue)-\(model)")
        }
        let groups = AggregationEngine.groupByModel(records: [record(.hermes, "moonshotai/kimi-k2.6"), record(.kimiCode, "kimi-k2.6"), record(.openCode, "gpt-5.5")], range: .all, now: now)
        try expect(groups["kimi-k2.6"]?.totalTokens == 20 && groups.count == 2, "one model is one group, whatever a tool calls it")
        let summary = UsageStore.makeWidgetSummary(records: [record(.hermes, "moonshotai/kimi-k2.6")], budgets: [], budgetProgressMode: .tokens, now: now)
        try expect(summary.modelTotals == ["kimi-k2.6": 10], "the widget shows display names")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-model-search-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(atPath: url.path + "-wal")
            try? FileManager.default.removeItem(atPath: url.path + "-shm")
        }
        let repository = PersistentUsageRepository(dbURL: url)
        repository.upsert([record(.hermes, "anthropic/claude-opus-4.7"), record(.claudeCode, "claude-opus-4-7"), record(.codeX, "gpt-5.5")])
        let store = UsageStore(repository: repository, widgetSummaryURL: nil)
        store.searchText = "claude-opus-4-7"
        try expect(store.filteredRecords(now: now).count == 2, "searching a display name finds every spelling")
    }

    static func modelBreakdownGroupsSpellingsAndSplitsByTool() throws {
        let now = Date()
        func record(_ tool: ToolKind, _ model: String, _ tokens: Int, cost: Decimal = 1, ago: TimeInterval = 0) -> UsageRecord {
            UsageRecord(source: tool, accountId: "a", apiKeyHash: "k", model: model, timestamp: now.addingTimeInterval(-ago), inputTokens: tokens, outputTokens: 0, cacheTokens: 0, estimatedCost: cost, rawSource: "r-\(tool.rawValue)-\(model)-\(tokens)-\(ago)")
        }
        let records = [
            record(.claudeCode, "claude-opus-4-7", 300),
            record(.hermes, "anthropic/claude-opus-4.7", 100),
            record(.claudeCode, "claude-opus-4-7", 50),
            record(.codeX, "gpt-6.2-sol", 450, cost: 4),
            record(.openCode, "qwen4-max", 20, ago: 40 * 86_400)
        ]
        let groups = AggregationEngine.modelBreakdown(records: records, range: .all, now: now)
        try expect(groups.map(\.model) == ["claude-opus-4-7", "gpt-6.2-sol", "qwen4-max"], "largest first, one entry per display name")
        let opus = groups[0]
        try expect(opus.usage.totalTokens == 450 && opus.usage.requestCount == 3, "every spelling counts toward the model")
        try expect(opus.tools[.claudeCode]?.totalTokens == 350 && opus.tools[.hermes]?.totalTokens == 100 && opus.tools.count == 2, "each tool's part is kept")
        try expect(opus.storedNames == ["anthropic/claude-opus-4.7", "claude-opus-4-7"], "the stored names are listed once each")
        try expect(groups[1].model == "gpt-6.2-sol" && groups[1].usage.totalTokens == opus.usage.totalTokens, "equal totals are ordered by name")
        try expect(AggregationEngine.modelBreakdown(records: records, range: .today, now: now).map(\.model) == ["claude-opus-4-7", "gpt-6.2-sol"], "the range filters records")

        let shares = ModelShare.toolShares(opus.tools, metric: .tokens)
        try expect(shares.map(\.tool) == [.claudeCode, .hermes] && abs(shares[0].fraction - 350.0 / 450) < 1e-12, "tool shares are of the model's own total, largest first")
        try expect(ModelShare.toolShares(opus.tools, metric: .requests).map(\.fraction).reduce(0, +) == 1, "request shares add up")
        try expect(ModelShare.toolShares([:], metric: .tokens).isEmpty, "no tools, no shares")

        // The dashboard snapshot carries the same groups under the active filters.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenscope-model-breakdown-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(atPath: url.path + "-wal")
            try? FileManager.default.removeItem(atPath: url.path + "-shm")
        }
        let repository = PersistentUsageRepository(dbURL: url)
        repository.upsert(records)
        let store = UsageStore(repository: repository, widgetSummaryURL: nil)
        store.selectedRange = .all
        store.rebuildDashboardSnapshot(now: now)
        try expect(store.dashboardSnapshot.modelGroups == groups, "the snapshot holds the model breakdown")
        store.selectedTool = .hermes
        store.rebuildDashboardSnapshot(now: now)
        try expect(store.dashboardSnapshot.modelGroups.map(\.model) == ["claude-opus-4-7"] && store.dashboardSnapshot.modelGroups[0].usage.totalTokens == 100, "the tool filter applies")
        store.selectedTool = nil
        store.searchText = "qwen"
        store.rebuildDashboardSnapshot(now: now)
        try expect(store.dashboardSnapshot.modelGroups.map(\.model) == ["qwen4-max"], "the search applies")
    }

    static func modelShareSlicesFoldTheTailIntoOther() throws {
        func group(_ model: String, _ tokens: Int, cost: Decimal, tools: [ToolKind: Int]) -> ModelUsageBreakdown {
            var byTool: [ToolKind: AggregatedUsage] = [:]
            for (tool, value) in tools { byTool[tool] = AggregatedUsage(inputTokens: value, totalTokens: value, estimatedCost: cost * Decimal(value) / Decimal(tokens), requestCount: 1) }
            return ModelUsageBreakdown(model: model, usage: AggregatedUsage(inputTokens: tokens, totalTokens: tokens, estimatedCost: cost, requestCount: tools.count), tools: byTool, storedNames: [model])
        }
        let groups = [
            group("a", 500, cost: 1, tools: [.claudeCode: 500]),
            group("b", 200, cost: 0, tools: [.codeX: 200]),
            group("c", 150, cost: 3, tools: [.openCode: 100, .claudeCode: 50]),
            group("d", 100, cost: 2, tools: [.hermes: 100]),
            group("e", 50, cost: 4, tools: [.openCode: 30, .kimiCode: 20])
        ]
        let all = ModelShare.slices(groups, metric: .tokens, maxSlices: 5)
        try expect(all.map(\.id) == ["a", "b", "c", "d", "e"] && !all.contains { $0.isOther }, "as many models as slices: no merged slice")
        try expect(abs(all.map(\.fraction).reduce(0, +) - 1) < 1e-12 && abs(all[0].fraction - 0.5) < 1e-12, "fractions are of the total")

        let folded = ModelShare.slices(groups, metric: .tokens, maxSlices: 3)
        try expect(folded.map(\.id) == ["a", "b", ModelShare.otherSliceID] && folded[2].isOther, "the largest keep a slice, the rest merge last")
        let other = folded[2]
        try expect(other.models.map(\.model) == ["c", "d", "e"] && other.value == 300 && abs(other.fraction - 0.3) < 1e-12, "the merged slice sums its models")
        try expect(other.usage.totalTokens == 300 && other.usage.requestCount == 5, "the merged slice's usage is the sum")
        try expect(other.tools[.openCode]?.totalTokens == 130 && other.tools[.claudeCode]?.totalTokens == 50 && other.tools[.hermes]?.totalTokens == 100 && other.tools[.kimiCode]?.totalTokens == 20, "the merged slice keeps each tool's part")

        // Another metric reorders, and a model with no value in it gets no slice.
        let byCost = ModelShare.slices(groups, metric: .cost, maxSlices: 7)
        try expect(byCost.map(\.id) == ["e", "c", "d", "a"], "slices follow the metric; zero-cost models are left out")
        try expect(abs(byCost[0].fraction - 0.4) < 1e-12, "cost fractions are of the total cost")
        try expect(ModelShare.ranked(groups, by: .cost).map(\.model) == ["e", "c", "d", "a", "b"], "ranking keeps every model")
        try expect(ModelShare.slices([], metric: .tokens, maxSlices: 6).isEmpty && ModelShare.slices([group("z", 0, cost: 0, tools: [:])], metric: .tokens, maxSlices: 6).isEmpty, "nothing to chart, no slices")
        try expect(ModelShare.slices(groups, metric: .tokens, maxSlices: 1).map(\.id) == [ModelShare.otherSliceID], "one slice holds everything")

        // Hit testing: clockwise from 12 o'clock — a (50%) covers the right half, b (20%) the next fifth.
        let ring = ModelShare.slices(groups, metric: .tokens, maxSlices: 5)
        let center = CGPoint(x: 100, y: 100)
        func hit(_ x: Double, _ y: Double) -> String? { ModelShare.slice(at: CGPoint(x: x, y: y), center: center, innerRadius: 60, outerRadius: 100, in: ring)?.id }
        try expect(hit(180, 100) == "a" && hit(101, 20) == "a", "3 o'clock and just past 12 are in the first slice")
        try expect(hit(99, 180) == "b" && hit(30, 120) == "c", "the slices follow clockwise")
        try expect(hit(99, 20) == "e", "just before 12 is the last slice")
        try expect(hit(100, 100) == nil && hit(150, 100) == nil && hit(205, 100) == nil, "the hole and the outside hit nothing")
        try expect(ModelShare.slice(at: CGPoint(x: 180, y: 100), center: center, innerRadius: 0, outerRadius: 100, in: []) == nil, "no slices, no hit")
    }

    static func usageTimesAreLocal24HourTimes() throws {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 14, minute: 3, second: 27))!
        try expect(TimeFormatting.full(date) == "2026-12-09 14:03:27", "full time, got \(TimeFormatting.full(date))")
        try expect(TimeFormatting.short(date) == "12-09 14:03", "short time, got \(TimeFormatting.short(date))")
        let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 7, minute: 5, second: 9))!
        try expect(TimeFormatting.full(morning) == "2026-01-02 07:05:09", "zero-padded, got \(TimeFormatting.full(morning))")
    }
}

final class SQLiteTestDB {
    private var db: OpaquePointer?

    init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            let message = db.flatMap { sqlite3_errmsg($0).map { String(cString: $0) } } ?? "unknown sqlite open error"
            throw TestFailure(message)
        }
    }

    deinit { sqlite3_close(db) }

    func exec(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "unknown sqlite exec error"
            if let error { sqlite3_free(error) }
            throw TestFailure(message)
        }
    }
}

struct TestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

// MARK: - Antigravity fixtures

/// Protobuf encoding, enough to build Antigravity `gen_metadata` / `steps` blobs.
private func pbVarint(_ value: UInt64) -> [UInt8] {
    var value = value
    var bytes: [UInt8] = []
    repeat {
        var byte = UInt8(value & 0x7F)
        value >>= 7
        if value != 0 { byte |= 0x80 }
        bytes.append(byte)
    } while value != 0
    return bytes
}

private func pbInt(_ number: Int, _ value: Int) -> [UInt8] {
    pbVarint(UInt64(number << 3)) + pbVarint(UInt64(value))
}

private func pbBytes(_ number: Int, _ payload: [UInt8]) -> [UInt8] {
    pbVarint(UInt64(number << 3 | 2)) + pbVarint(UInt64(payload.count)) + payload
}

private func pbString(_ number: Int, _ text: String) -> [UInt8] {
    pbBytes(number, Array(text.utf8))
}

/// A `ModelUsageStats`: `output` is thinking + response, as Antigravity writes it.
private func agyUsage(messageId: String, input: Int, output: Int, thinking: Int = 0, cacheRead: Int = 0) -> [UInt8] {
    var usage = pbInt(1, 1427) + pbInt(2, input) + pbInt(3, output)
    if cacheRead > 0 { usage += pbInt(5, cacheRead) }
    usage += pbInt(6, 24) + pbString(7, messageId)
    if thinking > 0 { usage += pbInt(9, thinking) }
    return usage + pbInt(10, output - thinking) + pbString(11, messageId)
}

/// A `CortexStepGeneratorMetadata` as Antigravity stores it: the step indices, the execution id, and
/// a chat model carrying a prompt, the usage, `retry_infos` (which repeat the successful attempt),
/// the response model and the `request_id` custom metadata. `usage: nil` is a call still running.
private func agyGeneration(requestId: String?, messageId: String, input: Int, output: Int, thinking: Int = 0, cacheRead: Int = 0, model: String = "gemini-4-carbon", steps: [Int] = [1], extraAttempts: [(id: String, input: Int)] = [], createdAt: Int? = nil, usage: Bool = true) -> [UInt8] {
    var chat = pbString(1, "You are Antigravity.") + pbInt(3, 1427)
    let final = agyUsage(messageId: messageId, input: input, output: output, thinking: thinking, cacheRead: cacheRead)
    if usage { chat += pbBytes(4, final) }
    if let createdAt { chat += pbBytes(9, pbBytes(4, pbInt(1, createdAt) + pbInt(2, 500_000_000))) }
    for attempt in extraAttempts {
        chat += pbBytes(17, pbBytes(2, agyUsage(messageId: attempt.id, input: attempt.input, output: 0)) + pbString(3, "RESOURCE_EXHAUSTED") + pbString(4, "trace"))
    }
    if usage { chat += pbBytes(17, pbBytes(2, final) + pbString(4, "trace")) }
    chat += pbString(19, model)
    if let requestId { chat += pbBytes(20, pbString(1, "request_id") + pbString(2, requestId)) }
    chat += pbBytes(20, pbString(1, "model_enum") + pbString(2, "MODEL_PLACEHOLDER_M427"))
    chat += pbString(21, "Gemini 4 Carbon (High)")
    let indices = steps.flatMap { pbVarint(UInt64($0)) }
    return pbBytes(2, indices) + pbString(4, "exec-\(requestId ?? messageId)") + pbBytes(1, chat)
}

/// A `CortexStepMetadata` created at `seconds`.
private func agyStep(createdAt seconds: Int) -> [UInt8] {
    pbBytes(1, pbInt(1, seconds) + pbInt(2, 137_000_000)) + pbInt(3, 2)
}

private func agyHex(_ bytes: [UInt8]) -> String {
    "X'" + bytes.map { String(format: "%02X", $0) }.joined() + "'"
}

/// Runs `sql` against the database at `path`, creating it with Antigravity's conversation schema first.
private func agyExec(_ path: String, _ sql: String) {
    var db: OpaquePointer?
    guard sqlite3_open(path, &db) == SQLITE_OK else { return }
    defer { sqlite3_close(db) }
    let schema = """
    CREATE TABLE IF NOT EXISTS steps (idx integer, step_type integer NOT NULL DEFAULT 0, status integer NOT NULL DEFAULT 0, metadata blob, step_payload blob, PRIMARY KEY (idx));
    CREATE TABLE IF NOT EXISTS gen_metadata (idx integer, data blob, size integer NOT NULL DEFAULT 0, PRIMARY KEY (idx));
    """
    sqlite3_exec(db, schema + sql, nil, nil, nil)
}

private func agyInsert(_ path: String, idx: Int, _ generation: [UInt8]) {
    agyExec(path, "INSERT OR REPLACE INTO gen_metadata (idx, data) VALUES (\(idx), \(agyHex(generation)));")
}

/// A `SyncFolder` in memory.
actor MemorySyncFolder: SyncFolder {
    var files: [String: Data] = [:]
    var reads = 0

    func set(_ name: String, _ data: Data) { files[name] = data }
    func list() -> [(name: String, size: Int?)] { files.map { ($0.key, $0.value.count) } }
    func read(_ name: String) -> Data? {
        reads += 1
        return files[name]
    }
    func write(_ name: String, _ data: Data) { files[name] = data }
    func delete(_ name: String) { files[name] = nil }
}
