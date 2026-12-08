import Foundation
import SQLite3

/// Reads MiniMax Code: the desktop app (`MiniMax Code.app`) and the `mcode` CLI. Both run the same
/// local runtime on the same data directory, `~/.minimax` (`$MINIMAX_DATA_DIR` overrides it; other
/// builds use `~/.minimax-<name>`; `~/.mavis` is a link to it), so they are one source. The runtime
/// writes one row per assistant message that reports usage to the `local_runtime_token_usage` table of
/// `<data dir>/v2/sqlite/runtime-state.sqlite` (WAL mode):
///
///     session_id, agent_name, framework_type, turn_id, model, ts (ms), input_tokens, output_tokens,
///     reasoning_tokens, cache_read_tokens, cache_write_tokens, cost_usd, raw
///
/// The counts are the message's pi-ai `Usage`: `input` is the uncached input, cache reads and writes
/// are counted apart from it, and reasoning is reported apart from `output` (MiniMax's own totals add
/// the two), so output is `output_tokens + reasoning_tokens`. Failed attempts are not written.
/// `cost_usd` is the runtime's own price from its model catalog. It is 0 on a Token Plan (subscription)
/// model, which, as for the other subscription tools, is then estimated at list prices.
///
/// Rows are only ever inserted, or deleted with their session or a rewound turn. Keys are made from a
/// row's content (session, turn, time, tokens), not its row id, so a rebuilt database or a second path
/// to the same one adds nothing twice. The cursor is the newest `ts` read, with a 24-hour lookback.
public struct MiniMaxCodeUsageAdapter: UsageAdapter {
    public let id = "minimax-code-sqlite"
    public let tool: ToolKind = .miniMaxCode
    public let displayName = "MiniMax Code SQLite"
    public let capabilities: AdapterCapabilities = [.supportsLocalLogs, .supportsCostEstimation]
    private let defaultRoots: [String]
    private let incrementalLookbackSeconds: Double = 24 * 60 * 60

    public init(defaultRoots: [String] = MiniMaxCodeUsageAdapter.defaultRoots()) {
        self.defaultRoots = defaultRoots
    }

    /// `$MINIMAX_DATA_DIR` when that is set (the CLI honours it), then `~/.minimax` and every
    /// `~/.minimax-<name>` data directory.
    public static func defaultRoots(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String] {
        var roots: [String] = []
        if let dir = environment["MINIMAX_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty {
            roots.append((dir as NSString).expandingTildeInPath)
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [])
            .filter { $0 == ".minimax" || $0.hasPrefix(".minimax-") }
            .sorted()
        roots.append(contentsOf: names.map { (home as NSString).appendingPathComponent($0) })
        if !names.contains(".minimax") { roots.append((home as NSString).appendingPathComponent(".minimax")) }
        return roots
    }

    /// The usage databases under `roots`, once each. A root is a data directory or the database
    /// itself; links are resolved, so `~/.mavis` and `~/.minimax` count once.
    public static func discoverDatabases(roots: [String]) -> [String] {
        var seen = Set<String>()
        var databases: [String] = []
        for root in roots {
            let expanded = (root as NSString).expandingTildeInPath
            let path = expanded.hasSuffix(".sqlite") ? expanded : (expanded as NSString).appendingPathComponent("v2/sqlite/runtime-state.sqlite")
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let resolved = (path as NSString).resolvingSymlinksInPath
            if seen.insert(resolved).inserted { databases.append(path) }
        }
        return databases
    }

    public func refresh(source: UsageSource, pricing: [ModelPricing], cursorStore: UsageCursorStore? = nil, fullScan: Bool = false) async throws -> [UsageRecord] {
        guard source.isEnabled else { throw AdapterError.sourceDisabled }
        let databases = Self.discoverDatabases(roots: source.localLogPath.isEmpty ? defaultRoots : [source.localLogPath])
        var all: [UsageRecord] = []
        for path in databases {
            let since = fullScan ? nil : cursorStore?.refreshCursor(source: tool, rawSource: path)
            let records = Self.readUsage(path: path, pricing: pricing, sinceMilliseconds: since.map { max(0, $0 - incrementalLookbackSeconds) * 1000 })
            all.append(contentsOf: records)
            if let newest = records.map(\.timestamp.timeIntervalSince1970).max() {
                cursorStore?.setRefreshCursor(source: tool, rawSource: path, position: max(newest, since ?? 0))
            }
        }
        return all
    }

    static func readUsage(path: String, pricing: [ModelPricing], sinceMilliseconds: Double?) -> [UsageRecord] {
        guard let db = ReadOnlySQLite.open(path) else { return [] }
        defer { sqlite3_close(db) }
        var sql = """
        SELECT session_id, agent_name, turn_id, model, ts, input_tokens, output_tokens, reasoning_tokens,
               cache_read_tokens, cache_write_tokens, cost_usd
        FROM local_runtime_token_usage
        """
        if sinceMilliseconds != nil { sql += "\nWHERE ts > ?" }
        sql += "\nORDER BY ts ASC, id ASC"
        var statement: OpaquePointer?
        // A runtime that hasn't created the table yet has nothing to read.
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        if let sinceMilliseconds { sqlite3_bind_double(statement, 1, sinceMilliseconds) }
        var records: [UsageRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let row = Row(
                sessionId: text(statement, 0) ?? "",
                agentName: text(statement, 1),
                turnId: text(statement, 2),
                model: text(statement, 3),
                timestampMilliseconds: sqlite3_column_int64(statement, 4),
                input: Int(sqlite3_column_int64(statement, 5)),
                output: Int(sqlite3_column_int64(statement, 6)),
                reasoning: Int(sqlite3_column_int64(statement, 7)),
                cacheRead: Int(sqlite3_column_int64(statement, 8)),
                cacheWrite: Int(sqlite3_column_int64(statement, 9)),
                costUSD: sqlite3_column_type(statement, 10) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 10)
            )
            if let record = parse(row, rawSource: "\(path):local_runtime_token_usage", pricing: pricing) {
                records.append(record)
            }
        }
        return records
    }

    /// One row of `local_runtime_token_usage`.
    public struct Row: Sendable {
        public var sessionId: String
        public var agentName: String?
        public var turnId: String?
        public var model: String?
        public var timestampMilliseconds: Int64
        public var input: Int
        public var output: Int
        public var reasoning: Int
        public var cacheRead: Int
        public var cacheWrite: Int
        public var costUSD: Double?

        public init(sessionId: String, agentName: String?, turnId: String?, model: String?, timestampMilliseconds: Int64, input: Int, output: Int, reasoning: Int, cacheRead: Int, cacheWrite: Int, costUSD: Double?) {
            self.sessionId = sessionId
            self.agentName = agentName
            self.turnId = turnId
            self.model = model
            self.timestampMilliseconds = timestampMilliseconds
            self.input = input
            self.output = output
            self.reasoning = reasoning
            self.cacheRead = cacheRead
            self.cacheWrite = cacheWrite
            self.costUSD = costUSD
        }
    }

    public static func parse(_ row: Row, rawSource: String, pricing: [ModelPricing]) -> UsageRecord? {
        let input = max(0, row.input)
        let output = max(0, row.output) + max(0, row.reasoning)
        let cacheRead = max(0, row.cacheRead)
        let cacheWrite = max(0, row.cacheWrite)
        guard input + output + cacheRead + cacheWrite > 0 else { return nil }
        let requestId = [row.sessionId, row.turnId ?? "", String(row.timestampMilliseconds), String(row.input), String(row.output), String(row.reasoning), String(row.cacheRead), String(row.cacheWrite)].joined(separator: "|")
        var record = UsageRecord(
            source: .miniMaxCode,
            accountId: row.sessionId.isEmpty ? "MiniMax Code Local" : row.sessionId,
            apiKeyHash: row.agentName.flatMap { $0.isEmpty ? nil : $0 } ?? "local-minimax-code",
            model: modelName(row.model),
            timestamp: Date(timeIntervalSince1970: Double(row.timestampMilliseconds) / 1000),
            inputTokens: input,
            outputTokens: output,
            cacheTokens: cacheRead + cacheWrite,
            cacheCreationTokens: cacheWrite,
            requestId: requestId,
            rawSource: rawSource
        )
        if let cost = row.costUSD, cost > 0 {
            record.estimatedCost = Decimal(cost)
        } else {
            record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        }
        return record
    }

    /// The model without a provider in front (`minimax/MiniMax-M3` → `MiniMax-M3`), so it matches the
    /// pricing rows; "minimax" when the row names none.
    public static func modelName(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.split(separator: "/").last.map(String.init) ?? ""
        return name.isEmpty ? "minimax" : name
    }

    private static func text(_ statement: OpaquePointer?, _ index: Int32) -> String? {
        guard let value = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: value)
    }
}
