import Foundation

public enum LocalUsageParser {
    /// Whether `line` contains `marker`, compared byte by byte. The parsers' cheap gates run on every
    /// line of gigabytes of logs, some lines megabytes long (Codex keeps screenshots inline), and
    /// Foundation's `String.contains` was most of the time spent on them.
    static func has(_ line: String, _ marker: String) -> Bool {
        let found = line.utf8.withContiguousStorageIfAvailable { haystack -> Bool in
            marker.utf8.withContiguousStorageIfAvailable { needle -> Bool in
                guard haystack.count >= needle.count else { return false }
                return memmem(haystack.baseAddress, haystack.count, needle.baseAddress, needle.count) != nil
            } ?? line.contains(marker)
        }
        return found ?? line.contains(marker)
    }

    public static func parseClaudeLine(_ line: String, filePath: String, pricing: [ModelPricing]) -> UsageRecord? {
        // Cheap substring gate before the expensive JSON parse: a usage-bearing line is an
        // assistant message and always contains both markers, so anything missing them cannot
        // produce a record. This skips full JSONSerialization on the bulk of the log.
        guard has(line, "assistant"), has(line, "usage") else { return nil }
        guard let object = parseJSONObject(line),
              string(object["type"]) == "assistant",
              let message = object["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any] else { return nil }
        let input = int(usage["input_tokens"])
        let output = int(usage["output_tokens"])
        let cacheCreation = int(usage["cache_creation_input_tokens"])
        let cacheRead = int(usage["cache_read_input_tokens"])
        let cacheCreationDetail = usage["cache_creation"] as? [String: Any]
        let cacheDetailSum = int(cacheCreationDetail?["ephemeral_1h_input_tokens"]) + int(cacheCreationDetail?["ephemeral_5m_input_tokens"])
        // `cache_creation_input_tokens` is the canonical cache-creation total; the
        // `cache_creation.ephemeral_*` fields are a breakdown that sums to that same value.
        // Adding both double-counts cache (and inflates total), so use the breakdown only as a
        // fallback when the canonical field is absent.
        let cacheCreationTotal = cacheCreation > 0 ? cacheCreation : cacheDetailSum
        let cache = cacheCreationTotal + cacheRead
        guard input + output + cache > 0 else { return nil }
        let timestamp = parseDate(string(object["timestamp"])) ?? Date()
        let model = string(message["model"]) ?? "unknown"
        let requestId = string(message["id"]) ?? string(object["uuid"])
        var record = UsageRecord(source: .claudeCode, accountId: "ClaudeCode Local", apiKeyHash: "local-claude-code", model: model, timestamp: timestamp, inputTokens: input, outputTokens: output, cacheTokens: cache, cacheCreationTokens: cacheCreationTotal, requestId: requestId, rawSource: filePath)
        record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        return record
    }

    /// Codex usage events carry no model name — the active model is announced once per turn in a
    /// preceding `turn_context` event. The Codex adapter tracks the most recent one and threads it
    /// in via `model`; `nil` falls back to `"codex"`. An incremental read that resumes mid-turn
    /// (past this turn's `turn_context`) recovers the model from the persisted cursor instead, so
    /// the fallback is reached only when no model has ever been seen for the file. Returns the model
    /// for a `turn_context` line, else `nil`, so the adapter can use it as both a model-state
    /// updater and a cheap "is this a turn_context" gate.
    public static func codexModel(fromLine line: String) -> String? {
        codexTurnContext(fromLine: line)?.model
    }

    /// A `turn_context` line's model and turn id (either may be missing); nil for any other line.
    /// The turn id tells a fork's copy of its parent's turn from its own (`CodexFork`).
    public static func codexTurnContext(fromLine line: String) -> (model: String?, turnId: String?)? {
        guard has(line, "turn_context") else { return nil }
        guard let object = parseJSONObject(line),
              string(object["type"]) == "turn_context",
              let payload = object["payload"] as? [String: Any] else { return nil }
        return (string(payload["model"]), string(payload["turn_id"]))
    }

    public static func parseCodexLine(_ line: String, filePath: String, pricing: [ModelPricing], model: String? = nil) -> UsageRecord? {
        // Cheap substring gate: only `token_count` events carry usage, and they are a small
        // fraction of the (very large) Codex rollout logs. Skipping the JSON parse for every
        // other line is the single biggest win when rescanning gigabytes of sessions.
        guard has(line, "token_count") else { return nil }
        guard let object = parseJSONObject(line),
              string(object["type"]) == "event_msg",
              let payload = object["payload"] as? [String: Any],
              string(payload["type"]) == "token_count",
              let info = payload["info"] as? [String: Any] else { return nil }
        // Use the per-event delta only. `total_token_usage` is the session-running cumulative
        // counter; treating it as one request's usage — and re-adding it on every later event —
        // would inflate Codex totals by orders of magnitude, so skip events that lack a per-event
        // `last_token_usage` rather than falling back to the cumulative total.
        guard let usage = info["last_token_usage"] as? [String: Any] else { return nil }
        // Codex follows OpenAI accounting where `total_tokens == input_tokens + output_tokens`:
        //  • `cached_input_tokens` is a SUBSET of `input_tokens` (cache reads), and
        //  • `reasoning_output_tokens` is a SUBSET of `output_tokens`.
        // The app models input/output/cache as disjoint buckets that sum to the total, so split
        // cached tokens out of the input and keep output as-is (it already includes reasoning).
        // Adding them on top — as before — double-counted cache and reasoning.
        let cache = int(usage["cached_input_tokens"])
        let input = max(0, int(usage["input_tokens"]) - cache)
        let output = int(usage["output_tokens"])
        guard input + output + cache > 0 else { return nil }
        let timestamp = parseDate(string(object["timestamp"])) ?? Date()
        let resolvedModel = model ?? "codex"
        // Keyed on the session file's name, not its path, so a session moved to archived_sessions/
        // isn't counted twice (see `CodexDedupeKey`).
        let requestId = CodexDedupeKey.requestId(filePath: filePath, timestamp: timestamp, input: input, output: output, cache: cache)
        var record = UsageRecord(source: .codeX, accountId: "Codex Local", apiKeyHash: "local-codex", model: resolvedModel, timestamp: timestamp, inputTokens: input, outputTokens: output, cacheTokens: cache, requestId: requestId, rawSource: filePath)
        record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        return record
    }

    public static func parseOpenClawLine(_ line: String, filePath: String, pricing: [ModelPricing]) -> UsageRecord? {
        // Cheap substring gate before the full JSON parse: a record always comes from a line
        // carrying a `usage` object (directly or inside `messagesSnapshot`).
        guard has(line, "usage") else { return nil }
        guard let object = parseJSONObject(line) else { return nil }
        var message = object["message"] as? [String: Any]
        if message == nil, let data = object["data"] as? [String: Any], let snapshot = data["messagesSnapshot"] as? [[String: Any]] {
            message = snapshot.last { $0["usage"] != nil }
        }
        guard let message, let usage = message["usage"] as? [String: Any] else { return nil }
        let input = int(usage["input"])
        let output = int(usage["output"])
        let cacheWrite = int(usage["cacheWrite"])
        let cache = int(usage["cacheRead"]) + cacheWrite
        guard input + output + cache > 0 else { return nil }
        let timestamp = parseDate(string(object["timestamp"]) ?? string(object["ts"])) ?? Date(timeIntervalSince1970: Double(int(message["timestamp"])) / 1000.0)
        let model = string(message["model"]) ?? string(object["modelId"]) ?? "openclaw"
        var record = UsageRecord(source: .openClaw, accountId: string(object["sessionKey"]) ?? "OpenClaw Local", apiKeyHash: string(message["provider"]) ?? string(object["provider"]) ?? "local-openclaw", model: model, timestamp: timestamp, inputTokens: input, outputTokens: output, cacheTokens: cache, cacheCreationTokens: cacheWrite, requestId: string(object["id"]) ?? string(object["runId"]), rawSource: filePath)
        if let cost = usage["cost"] as? [String: Any], let total = decimal(cost["total"]) { record.estimatedCost = total } else { record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing) }
        return record
    }

    public static func parseHermesSessionRow(id: String, source: String?, userId: String?, model: String?, activityAt: Double, input: Int, output: Int, cacheRead: Int, cacheWrite: Int, reasoning: Int, cost: Double?, provider: String?, pricing: [ModelPricing]) -> UsageRecord? {
        let outputWithReasoning = output + reasoning
        let cache = cacheRead + cacheWrite
        guard input + outputWithReasoning + cache > 0 else { return nil }
        var record = UsageRecord(source: .hermes, accountId: userId ?? source ?? "Hermes Local", apiKeyHash: provider ?? "local-hermes", model: model ?? "unknown", timestamp: Date(timeIntervalSince1970: activityAt), inputTokens: input, outputTokens: outputWithReasoning, cacheTokens: cache, cacheCreationTokens: cacheWrite, estimatedCost: cost.map { Decimal($0) } ?? 0, requestId: id, rawSource: "~/.hermes/state.db:sessions")
        if record.estimatedCost == 0 { record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing) }
        return record
    }

    public static func parseOpenCodeMessageRow(id: String, sessionId: String, timeCreated: Double, data: String, rawSource: String, pricing: [ModelPricing]) -> UsageRecord? {
        guard let object = parseJSONObject(data) else { return nil }
        let usage = firstUsageDictionary(in: object)
        let cacheDict = usage["cache"] as? [String: Any]
        // OpenAI accounting: cachedInputTokens / cached_input_tokens are a SUBSET of input (the
        // cache-read portion already inside the input count), so subtract them from input and keep
        // them in the cache bucket — counting them in both inflates totals and over-bills cost (the
        // same handling as parseCodexLine). cacheReadTokens and the nested cache.read are disjoint.
        let cachedSubset = intFromKeys(usage, ["cachedInputTokens", "cached_input_tokens"])
        let rawInput = intFromKeys(usage, ["inputTokens", "input_tokens", "promptTokens", "prompt_tokens", "input"])
        let input = max(0, rawInput - cachedSubset)
        let output = intFromKeys(usage, ["outputTokens", "output_tokens", "completionTokens", "completion_tokens", "output"])
            + intFromKeys(usage, ["reasoningTokens", "reasoning_tokens", "reasoningOutputTokens", "reasoning_output_tokens", "reasoning"])
        let cacheRead = cachedSubset
            + intFromKeys(usage, ["cacheReadTokens", "cache_read_tokens", "cacheRead"])
            + intFromKeys(cacheDict ?? [:], ["read", "cacheRead", "cache_read_tokens", "cachedInputTokens", "cached_input_tokens"])
        let cacheWrite = intFromKeys(usage, ["cacheWriteTokens", "cache_write_tokens", "cacheCreationInputTokens", "cache_creation_input_tokens", "cacheWrite"])
            + intFromKeys(cacheDict ?? [:], ["write", "cacheWrite", "cache_write_tokens", "cacheCreationInputTokens", "cache_creation_input_tokens"])
        let cache = cacheRead + cacheWrite
        let cacheCreation = cacheWrite
        guard input + output + cache > 0 else { return nil }
        let provider = stringFromKeys(object, ["provider", "providerID", "providerId"])
            ?? stringFromKeys(usage, ["provider", "providerID", "providerId"])
        let model = stringFromKeys(object, ["model", "modelID", "modelId"])
            ?? stringFromKeys(usage, ["model", "modelID", "modelId"])
            ?? "opencode"
        let timestamp = parseDate(stringFromKeys(object, ["timeCreated", "time_created", "timestamp", "createdAt"]))
            ?? Date(timeIntervalSince1970: normalizedEpoch(timeCreated))
        let requestId = stringFromKeys(object, ["id", "requestId", "request_id"]) ?? id
        var record = UsageRecord(source: .openCode, accountId: sessionId, apiKeyHash: provider ?? "local-opencode", model: model, timestamp: timestamp, inputTokens: input, outputTokens: output, cacheTokens: cache, cacheCreationTokens: cacheCreation, requestId: requestId, rawSource: rawSource)
        if let cost = decimalFromKeys(usage, ["cost", "costUSD", "cost_usd", "estimatedCost", "estimated_cost"]) {
            record.estimatedCost = cost
        } else {
            record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        }
        return record
    }

    /// ZCode (a Codex-style coding-agent CLI) writes one `model_io` line per model request to
    /// `~/.zcode/cli/rollout/model-io-*.jsonl`. Each line carries `response.usage` and the real
    /// model name in `model.modelId` (e.g. "GLM-5.2"), so no alias mapping is needed. `inputTokens`
    /// already includes cache read+write (totalTokens == inputTokens + outputTokens), so split the
    /// cache out of input into the app's disjoint buckets — otherwise cache is double-counted.
    public static func parseZCodeLine(_ line: String, filePath: String, pricing: [ModelPricing]) -> UsageRecord? {
        // Cheap substring gate before the (large) JSON parse: only model_io lines carry usage.
        guard has(line, "model_io"), has(line, "usage") else { return nil }
        guard let object = parseJSONObject(line),
              string(object["type"]) == "model_io",
              let response = object["response"] as? [String: Any],
              let usage = response["usage"] as? [String: Any] else { return nil }
        let cacheRead = int(usage["cacheReadTokens"])
        let cacheWrite = int(usage["cacheWriteTokens"])
        let cache = cacheRead + cacheWrite
        let output = int(usage["outputTokens"])
        let input = max(0, int(usage["inputTokens"]) - cache)
        guard input + output + cache > 0 else { return nil }
        let modelDict = object["model"] as? [String: Any]
        let model = string(modelDict?["modelId"]) ?? string(response["modelId"]) ?? "zcode"
        let provider = string(modelDict?["providerId"])
        let timestamp = parseDate(string(object["completedAt"]) ?? string(object["startedAt"])) ?? Date()
        // Key on requestId + attempt: a retried request reuses the requestId but is a separate billed
        // call, so the attempt keeps them from collapsing into one dedupe key.
        let requestId = string(object["requestId"]).map { "\($0)#\(int(object["attempt"]))" }
        var record = UsageRecord(source: .zCode, accountId: string(object["sessionId"]) ?? "ZCode Local", apiKeyHash: provider ?? "local-zcode", model: model, timestamp: timestamp, inputTokens: input, outputTokens: output, cacheTokens: cache, cacheCreationTokens: cacheWrite, requestId: requestId, rawSource: filePath)
        record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        return record
    }

    /// Qoder (Alibaba's AI IDE) stores one row per chat message in its `chat_message` table; token
    /// usage is a JSON blob in `token_info` and the model in `model_info`. The exact field names
    /// inside those blobs are not yet pinned down from real data (the table is empty until Qoder is
    /// used), so parse defensively — accept a flat usage object or one nested under `usage`/`tokens`,
    /// and match the usual snake/camel-case names.
    ///
    /// Accounting uses the disjoint input/output/cache buckets the rest of the app expects, with one
    /// OpenAI-specific correction: `cached_input_tokens`/`cached_tokens` are a SUBSET of the input
    /// count (the cache-read portion already inside `input_tokens`), so they are subtracted from
    /// input and moved into the cache bucket — otherwise those tokens would be counted twice and
    /// over-bill cost (the same handling as `parseCodexLine`). The `cache_read*` / nested
    /// `cache.read` families are genuinely disjoint from input and are added as-is.
    ///
    /// The per-message `id` (a unique primary key) is used as the dedupe id: several messages can
    /// share one `request_id`, so keying on `request_id` would collapse them and undercount tokens.
    /// Qoder CN's records keep the key namespace they had as a tool of their own (`QoderEdition`).
    public static func parseQoderMessageRow(edition: QoderEdition = .international, id: String, sessionId: String, tokenInfo: String, modelInfo: String?, gmtCreate: Double, fallbackModel: String? = nil, modelAliases: [String: String] = [:], rawSource: String, pricing: [ModelPricing]) -> UsageRecord? {
        guard let parsed = parseJSONObject(tokenInfo) else { return nil }

        // Pull raw counts out of one dictionary. `cachedSubset` is the OpenAI cache-read that lives
        // *inside* the input count; `cacheReadDisjoint` is a separate bucket added on top.
        func extract(_ d: [String: Any]) -> (rawInput: Int, output: Int, cachedSubset: Int, cacheReadDisjoint: Int, cacheWrite: Int) {
            let cacheDict = d["cache"] as? [String: Any] ?? [:]
            let rawInput = intFromKeys(d, ["input_tokens", "inputTokens", "prompt_tokens", "promptTokens", "input", "prompt"])
            let output = intFromKeys(d, ["output_tokens", "outputTokens", "completion_tokens", "completionTokens", "output", "completion"])
                + intFromKeys(d, ["reasoning_output_tokens", "reasoning_tokens", "reasoningOutputTokens", "reasoningTokens", "reasoning"])
            let cachedSubset = intFromKeys(d, ["cached_input_tokens", "cachedInputTokens", "cached_tokens", "cachedTokens"])
            let cacheReadDisjoint = intFromKeys(d, ["cache_read_tokens", "cacheReadTokens", "cache_read", "cacheRead"])
                + intFromKeys(cacheDict, ["read", "cacheRead", "cache_read_tokens"])
            let cacheWrite = intFromKeys(d, ["cache_creation_input_tokens", "cache_write_tokens", "cacheWriteTokens", "cacheCreationInputTokens", "cache_write", "cacheWrite", "cache_creation"])
                + intFromKeys(cacheDict, ["write", "cacheWrite", "cache_write_tokens", "cacheCreationInputTokens", "cache_creation_input_tokens"])
            return (rawInput, output, cachedSubset, cacheReadDisjoint, cacheWrite)
        }

        // `token_info` is usually the usage object itself. Only when the top level carries no token
        // counts do we fall back to a nested `usage`/`tokens` object — this also stops a sibling
        // `cost` object from shadowing real flat token counts.
        var usageDict = parsed
        var t = extract(parsed)
        if t.rawInput + t.output + t.cachedSubset + t.cacheReadDisjoint + t.cacheWrite == 0 {
            let nested = firstUsageDictionary(in: parsed)
            if !nested.isEmpty { t = extract(nested); usageDict = nested }
        }
        let cacheWrite = t.cacheWrite
        let cache = t.cacheReadDisjoint + t.cachedSubset + cacheWrite
        let input = max(0, t.rawInput - t.cachedSubset)
        let output = t.output
        guard input + output + cache > 0 else { return nil }

        // Resolve the model with priority: model_info on the message (a JSON object, a bare string,
        // or a JSON-encoded quoted string), then the per-request/session `fallbackModel` the adapter
        // supplies, then "qoder". Qoder leaves model_info empty and records the real model (e.g.
        // "qmodel_latest") in chat_record.extra.modelConfig.key / chat_session.preferred_model_info,
        // which the adapter passes in as fallbackModel.
        var provider: String? = nil
        var modelFromInfo: String? = nil
        if let modelInfo, !modelInfo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let modelObject = parseJSONObject(modelInfo) {
                modelFromInfo = stringFromKeys(modelObject, ["model", "modelId", "modelID", "modelName", "model_name", "model_key", "modelKey", "key", "name", "id"])
                provider = stringFromKeys(modelObject, ["provider", "providerId", "providerID", "vendor", "source"])
            } else {
                modelFromInfo = bareModelString(modelInfo)
            }
        }
        let fallback = fallbackModel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAlias = modelFromInfo ?? (fallback?.isEmpty == false ? fallback : nil) ?? "qoder"
        // Qoder stores short aliases (qmodel_latest, gm51model, …); map to the human-readable name
        // ("Qwen3.7-Max", "GLM-5.2") supplied by the adapter from the app bundle, else keep the alias.
        let model = modelAliases[resolvedAlias] ?? resolvedAlias

        let timestamp = Date(timeIntervalSince1970: normalizedEpoch(gmtCreate))
        let key = Dedupe.makeKey(namespace: edition.keyNamespace, requestId: id, timestamp: timestamp, model: model, inputTokens: input, outputTokens: output, cacheTokens: cache, rawSource: rawSource)
        var record = UsageRecord(source: .qoder, accountId: sessionId, apiKeyHash: provider ?? edition.localIdentity, model: model, timestamp: timestamp, inputTokens: input, outputTokens: output, cacheTokens: cache, cacheCreationTokens: cacheWrite, requestId: id, dedupeKey: key, rawSource: rawSource)
        // Cost may be a flat number on the usage/parsed object, or a nested {cost:{total:..}}
        // breakdown (the OpenClaw shape). Prefer a source-provided cost; otherwise estimate.
        let costKeys = ["cost", "costUSD", "cost_usd", "estimatedCost", "estimated_cost", "total_cost", "totalCost"]
        let nestedCost = ((usageDict["cost"] as? [String: Any]) ?? (parsed["cost"] as? [String: Any]))
            .flatMap { decimalFromKeys($0, ["total", "totalCost", "total_cost", "usd", "amount"]) }
        if let cost = decimalFromKeys(usageDict, costKeys) ?? decimalFromKeys(parsed, costKeys) ?? nestedCost {
            record.estimatedCost = cost
        } else {
            record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        }
        return record
    }

    /// Normalises a non-JSON-object `model_info`: a JSON-encoded scalar string keeps its surrounding
    /// quotes through a plain read, so decode that case; returns nil for an empty value or a stray
    /// object/array fragment (not a usable model name) so the caller can fall back.
    private static func bareModelString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if trimmed.hasPrefix("\""), let data = trimmed.data(using: .utf8),
           let decoded = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String,
           !decoded.isEmpty {
            return decoded
        }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return nil }
        return trimmed
    }

    private static func parseJSONObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func string(_ value: Any?) -> String? {
        if let value = value as? String, !value.isEmpty { return value }
        return nil
    }

    static func int(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        // `Int(_:)` traps outside Int's range, and one such line would stop every refresh.
        if let value = value as? Double { return value.isFinite && abs(value) < 9.2e18 ? Int(value) : 0 }
        if let value = value as? String { return Int(value) ?? 0 }
        return 0
    }

    static func decimal(_ value: Any?) -> Decimal? {
        if let value = value as? Double { return Decimal(value) }
        if let value = value as? Int { return Decimal(value) }
        if let value = value as? String { return Decimal(string: value) }
        return nil
    }

    // ISO8601DateFormatter is very expensive to allocate and is thread-safe for parsing, so the
    // two configurations are created once and reused. Allocating a formatter per line (the
    // previous behaviour) dominated CPU time when scanning gigabytes of JSONL.
    // Configured once and only ever read from (`date(from:)`), which is thread-safe; the
    // `nonisolated(unsafe)` annotation vouches for that under Swift 6 strict concurrency.
    nonisolated(unsafe) private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let isoPlainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let date = isoFractionalFormatter.date(from: value) { return date }
        return isoPlainFormatter.date(from: value)
    }

    private static func normalizedEpoch(_ value: Double) -> Double {
        // Use the same seconds/millis cutoff as the SQLite adapters' WHERE clauses (>= is millis).
        value >= 10_000_000_000 ? value / 1000.0 : value
    }

    private static func firstUsageDictionary(in value: Any?) -> [String: Any] {
        if let dict = value as? [String: Any] {
            for key in ["usage", "tokens", "tokenUsage", "token_usage", "cost"] {
                if let usage = dict[key] as? [String: Any] { return usage }
            }
            for nested in dict.values {
                let found = firstUsageDictionary(in: nested)
                if !found.isEmpty { return found }
            }
        } else if let array = value as? [Any] {
            for item in array {
                let found = firstUsageDictionary(in: item)
                if !found.isEmpty { return found }
            }
        }
        return [:]
    }

    private static func intFromKeys(_ dict: [String: Any], _ keys: [String]) -> Int {
        for key in keys {
            let value = int(dict[key])
            if value != 0 { return value }
        }
        return 0
    }

    private static func decimalFromKeys(_ dict: [String: Any], _ keys: [String]) -> Decimal? {
        for key in keys {
            if let value = decimal(dict[key]) { return value }
        }
        return nil
    }

    private static func stringFromKeys(_ dict: [String: Any], _ keys: [String]) -> String? {
        for key in keys {
            if let value = string(dict[key]) { return value }
        }
        return nil
    }

}

public struct LocalJSONLUsageAdapter: UsageAdapter {
    /// Per-file state threaded through the parser so formats whose usage lines don't carry every
    /// field can recover it from an earlier line. Codex is the motivating case: a `token_count`
    /// event names no model — it's announced once per turn in a preceding `turn_context` line —
    /// so the adapter remembers the latest `model` here. Reset to empty at the start of each file.
    public struct LineContext: Sendable {
        public var model: String?
        /// Codex: the current turn is a fork's copy of its parent's turn, whose usage the parent's
        /// own log already holds (`CodexFork`). Not persisted: the copies are written all at once
        /// when the fork is made, so a later incremental read starts past them.
        public var inheritedTurn = false
        public init() {}
    }
    public typealias StatefulParser = @Sendable (_ line: String, _ filePath: String, _ pricing: [ModelPricing], _ context: inout LineContext) -> UsageRecord?

    public let id: String
    public let tool: ToolKind
    public let displayName: String
    public let capabilities: AdapterCapabilities = [.supportsLocalLogs, .supportsImport, .supportsCostEstimation]
    private let defaultGlobPatterns: [String]
    private let parser: StatefulParser
    /// The format is only ever appended to, a whole line at a time, so a cursor that no longer ends
    /// a line, or lies past the end, means the file was rewritten in place: it is read again from
    /// the start. Only for formats keyed by content, where a second read gives the same records
    /// (Pi, whose format migrations rewrite a session file and can shorten it).
    private let rereadsRewrittenFiles: Bool
    /// A line is read only once its newline is written: a last line without one stays after the
    /// cursor, to be read whole on the next pass. A cut-off JSON line doesn't parse, but a cut-off
    /// `key=value` line can, into the wrong record (Strix).
    private let readsOnlyEndedLines: Bool

    /// Stateless parser (one line → at most one record); for formats that name everything on each
    /// usage line, e.g. Claude and OpenClaw.
    public init(tool: ToolKind, displayName: String, defaultGlobPatterns: [String], parser: @escaping @Sendable (String, String, [ModelPricing]) -> UsageRecord?) {
        self.init(tool: tool, displayName: displayName, defaultGlobPatterns: defaultGlobPatterns) { line, path, pricing, _ in
            parser(line, path, pricing)
        }
    }

    /// Stateful parser that may read and update per-file `LineContext` (e.g. Codex model tracking).
    public init(tool: ToolKind, displayName: String, defaultGlobPatterns: [String], rereadsRewrittenFiles: Bool = false, readsOnlyEndedLines: Bool = false, statefulParser: @escaping StatefulParser) {
        self.id = tool.rawValue.lowercased() + "-local-jsonl"
        self.tool = tool
        self.displayName = displayName
        self.defaultGlobPatterns = defaultGlobPatterns
        self.rereadsRewrittenFiles = rereadsRewrittenFiles
        self.readsOnlyEndedLines = readsOnlyEndedLines
        self.parser = statefulParser
    }

    public func refresh(source: UsageSource, pricing: [ModelPricing], cursorStore: UsageCursorStore? = nil, fullScan: Bool = false) async throws -> [UsageRecord] {
        try await scan(source: source, pricing: pricing, cursorStore: cursorStore, fullScan: fullScan).records
    }

    public func scan(source: UsageSource, pricing: [ModelPricing], cursorStore: UsageCursorStore?, fullScan: Bool) async throws -> AdapterScanResult {
        guard source.isEnabled else { throw AdapterError.sourceDisabled }
        let paths = FileDiscovery.expand(paths: source.localLogPath.isEmpty ? defaultGlobPatterns : [source.localLogPath])
        var records: [UsageRecord] = []
        var fullyReadFiles: [String: Int64] = [:]
        var ingestedNames: Set<String>?
        for path in paths {
            if path.hasSuffix(".zst") {
                scanCompressed(path: path, pricing: pricing, cursorStore: cursorStore, fullScan: fullScan, ingestedNames: &ingestedNames, records: &records, fullyReadFiles: &fullyReadFiles)
                continue
            }
            guard let stream = InputStream(fileAtPath: path) else { continue }
            stream.open()
            defer { stream.close() }
            let fileSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            let rawCursor = fullScan ? 0 : Int64(cursorStore?.refreshCursor(source: tool, rawSource: path) ?? 0)
            var startOffset = max(0, min(rawCursor, fileSize))
            if rereadsRewrittenFiles, startOffset > 0,
               rawCursor > fileSize || (startOffset < fileSize && !Self.endsLine(at: startOffset, path: path)) {
                startOffset = 0
            }
            if startOffset > 0 { skipBytes(startOffset, in: stream) }
            let reader = LineReader(stream: stream)
            var context = LineContext()
            // Resume the model a previous pass established, so an incremental read that starts
            // mid-turn (past this turn's `turn_context`) keeps the real model instead of falling
            // back to "codex". Harmless for stateless formats — their context.model stays nil.
            if startOffset > 0 { context.model = cursorStore?.refreshCursorModel(source: tool, rawSource: path) }
            // The cursor and its model must describe the same byte: the file may grow while it is
            // read, so the cursor is where reading stopped, not the size taken before. A last line
            // without its newline that gave no record may still be being written; it stays after the
            // cursor (with the model from before it) and is read again whole on the next pass.
            var committedOffset = startOffset
            var committedModel = context.model
            while let line = reader.nextLine() {
                if readsOnlyEndedLines, !reader.lastLineEnded { break }
                let record = parser(line, path, pricing, &context)
                if let record { records.append(record) }
                if reader.lastLineEnded || record != nil {
                    committedOffset = startOffset + reader.bytesConsumed
                    committedModel = context.model
                }
            }
            cursorStore?.setRefreshCursor(source: tool, rawSource: path, position: Double(committedOffset), model: committedModel)
            // Started at byte 0 and reached the end without a read error: this pass saw the whole
            // file, so its records are everything the current parser derives from it.
            if startOffset == 0, !reader.hitReadError, reader.bytesRead >= fileSize {
                fullyReadFiles[path] = reader.bytesRead
            }
        }
        return AdapterScanResult(records: records, fullyReadFiles: fullyReadFiles)
    }

    /// A zstd-compressed log (`*.jsonl.zst`). Codex (0.173+) compresses a session once it goes cold,
    /// replacing `X.jsonl` with `X.jsonl.zst` — the same bytes, written once and never appended to.
    /// So a compressed log is read once:
    ///  • with a cursor of its own it has been read already (if its size still matches);
    ///  • with a cursor left by its uncompressed predecessor, reading resumes there, exactly as if
    ///    the file had stayed `X.jsonl`;
    ///  • if this Mac already stores records from a log of that name (a full rebuild clears cursors;
    ///    Codex moves sessions to archived_sessions/), it is only marked read. Codex rewrote older
    ///    logs when it moved them to its paginated format — dropping `turn_context` lines and
    ///    giving a forked session's events one timestamp — so reparsing those would replace stored
    ///    models with "codex" and store the fork's events again under new keys;
    ///  • otherwise it is read whole.
    /// A file that fails to decode is skipped without a cursor and retried on the next pass.
    private func scanCompressed(path: String, pricing: [ModelPricing], cursorStore: UsageCursorStore?, fullScan: Bool, ingestedNames: inout Set<String>?, records: inout [UsageRecord], fullyReadFiles: inout [String: Int64]) {
        guard let fileSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value else { return }
        var resume: (offset: Int64, model: String?)?
        if !fullScan, let cursorStore {
            if let cursor = cursorStore.refreshCursor(source: tool, rawSource: path) {
                if Int64(cursor) == fileSize { return }
            } else {
                let predecessor = String(path.dropLast(4))
                if let cursor = cursorStore.refreshCursor(source: tool, rawSource: predecessor) {
                    resume = (Int64(cursor), cursorStore.refreshCursorModel(source: tool, rawSource: predecessor))
                }
            }
        }
        if resume == nil, let cursorStore {
            if ingestedNames == nil { ingestedNames = cursorStore.ingestedLogNames(source: tool) }
            if ingestedNames?.contains(Self.uncompressedName(of: path)) == true {
                cursorStore.setRefreshCursor(source: tool, rawSource: path, position: Double(fileSize))
                return
            }
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped),
              Int64(data.count) == fileSize,
              let content = try? Zstd.decompressBytes(data) else { return }
        var context = LineContext()
        context.model = resume?.model
        content.withUnsafeBufferPointer { bytes in
            var start = Int(clamping: max(0, resume?.offset ?? 0))
            while start < bytes.count {
                let end = bytes[start...].firstIndex(of: 0x0A) ?? bytes.count
                if end > start {
                    let line = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
                    if let record = parser(line, path, pricing, &context) { records.append(record) }
                }
                start = end + 1
            }
        }
        cursorStore?.setRefreshCursor(source: tool, rawSource: path, position: Double(fileSize))
        if resume == nil { fullyReadFiles[path] = fileSize }
    }

    /// A log's file name without the `.zst` its compressed form adds.
    public static func uncompressedName(of path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.hasSuffix(".zst") ? String(name.dropLast(4)) : name
    }

    /// Whether the byte before `offset` is a newline, i.e. a cursor there sits at the start of a line.
    private static func endsLine(at offset: Int64, path: String) -> Bool {
        guard offset > 0, let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(offset - 1))) != nil,
              let byte = try? handle.read(upToCount: 1) else { return false }
        return byte.first == 0x0A
    }

    private func skipBytes(_ count: Int64, in stream: InputStream) {
        guard count > 0 else { return }
        var remaining = count
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while remaining > 0 {
            let toRead = min(chunk.count, Int(remaining))
            let read = stream.read(&chunk, maxLength: toRead)
            if read <= 0 { break }
            remaining -= Int64(read)
        }
    }
}

public enum FileDiscovery {
    public static func expand(paths: [String]) -> [String] {
        var results: [String] = []
        let maxFilesPerPattern = 10_000
        for raw in paths {
            let expanded = NSString(string: raw).expandingTildeInPath
            if let globbed = expandGlob(expanded, limit: maxFilesPerPattern) {
                results.append(contentsOf: globbed)
                continue
            }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                results.append(contentsOf: enumerateFiles(root: expanded, limit: maxFilesPerPattern))
            } else {
                results.append(expanded)
            }
        }
        return Array(Set(results)).filter { FileManager.default.fileExists(atPath: $0) }.sorted()
    }

    private static func expandGlob(_ pattern: String, limit: Int) -> [String]? {
        if let recursiveRange = pattern.range(of: "/**/") {
            let root = String(pattern[..<recursiveRange.lowerBound])
            let suffix = String(pattern[recursiveRange.upperBound...])
            guard suffix.hasPrefix("*.") else {
                // `root/**/name`: every file of exactly that name below `root` (Kimi's `wire.jsonl`).
                guard !suffix.isEmpty, !suffix.contains("/"), !suffix.contains("*") else { return nil }
                return enumerateFiles(root: root, extensions: ["/" + suffix], limit: limit)
            }
            let ext = String(suffix.dropFirst(1))
            return enumerateFiles(root: root, extensions: [ext], limit: limit)
        }
        guard pattern.contains("*") else { return nil }
        let ns = pattern as NSString
        let dir = ns.deletingLastPathComponent
        let last = ns.lastPathComponent
        guard last.hasPrefix("*.") else { return nil }
        let ext = String(last.dropFirst(1))
        return enumerateFiles(root: dir, extensions: [ext], limit: limit, recursive: false)
    }

    private static func enumerateFiles(root: String, extensions: [String] = [".jsonl", ".jsonl.zst", ".json", ".db", ".sqlite", ".sqlite3"], limit: Int, recursive: Bool = true) -> [String] {
        guard FileManager.default.fileExists(atPath: root) else { return [] }
        var results: [String] = []
        // Collect past `limit` (bounded against a pathological tree) so that, when truncating, we
        // can keep the newest files instead of whichever the enumerator happened to yield first.
        let hardCap = max(limit * 4, 40_000)
        if recursive {
            guard let enumerator = FileManager.default.enumerator(atPath: root) else { return [] }
            for case let file as String in enumerator {
                if extensions.contains(where: { file.hasSuffix($0) }) {
                    results.append((root as NSString).appendingPathComponent(file))
                    if results.count >= hardCap { break }
                }
            }
        } else if let files = try? FileManager.default.contentsOfDirectory(atPath: root) {
            for file in files where extensions.contains(where: { file.hasSuffix($0) }) {
                results.append((root as NSString).appendingPathComponent(file))
                if results.count >= hardCap { break }
            }
        }
        if results.count > limit {
            // Keep the most recently modified files; truncating in enumerator order could silently
            // drop the newest sessions and under-count recent usage.
            results = results
                .map { (path: $0, modified: modificationDate($0)) }
                .sorted { $0.modified > $1.modified }
                .prefix(limit)
                .map(\.path)
        }
        return results.sorted()
    }

    private static func modificationDate(_ path: String) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast
    }
}

final class LineReader {
    private let stream: InputStream
    private var buffer: [UInt8] = []
    /// Where the unconsumed bytes start in `buffer`, and how many of them are already known to hold
    /// no newline — so a line spanning many reads is scanned once, not once per read.
    private var start = 0
    private var scanned = 0
    private var eof = false
    private var chunk = [UInt8](repeating: 0, count: 64 * 1024)
    /// Bytes pulled from the stream, and whether a read failed — a failed read otherwise looks
    /// just like end of file, so these tell the caller whether it really saw the whole file.
    private(set) var bytesRead: Int64 = 0
    private(set) var hitReadError = false
    /// Bytes of the lines returned so far, newlines included, and whether the last one ended with
    /// a newline (the file's last line may not, or may be cut off mid-write).
    private(set) var bytesConsumed: Int64 = 0
    private(set) var lastLineEnded = false

    init(stream: InputStream) { self.stream = stream }

    /// The next line, or nil at end of file. Invalid UTF-8 is replaced (U+FFFD) rather than
    /// returned as nil: a nil here used to end the caller's loop, silently dropping every line
    /// after the bad one while the file still looked fully read.
    func nextLine() -> String? {
        while true {
            if let newline = buffer[(start + scanned)...].firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[start..<newline], as: UTF8.self)
                bytesConsumed += Int64(newline + 1 - start)
                lastLineEnded = true
                start = newline + 1
                scanned = 0
                return line
            }
            scanned = buffer.count - start
            if eof {
                guard start < buffer.count else { return nil }
                let line = String(decoding: buffer[start...], as: UTF8.self)
                bytesConsumed += Int64(buffer.count - start)
                lastLineEnded = false
                start = buffer.count
                scanned = 0
                return line
            }
            // Drop the consumed bytes only once they outweigh the rest, so a long line isn't copied
            // again on every read (that made a 274 MB Codex log take minutes).
            if start > 0, start >= buffer.count - start {
                buffer.removeSubrange(0..<start)
                start = 0
            }
            let read = stream.read(&chunk, maxLength: chunk.count)
            if read > 0 {
                buffer.append(contentsOf: chunk[0..<read])
                bytesRead += Int64(read)
            } else {
                if read < 0 { hitReadError = true }
                eof = true
            }
        }
    }
}
