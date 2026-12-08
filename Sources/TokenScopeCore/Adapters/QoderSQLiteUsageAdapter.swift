import Foundation
import SQLite3

/// Qoder ships as two apps that write the same database: Qoder and Qoder CN, the China build. They
/// are one tool, `.qoder`; the edition decides where the database is, which app bundle names the
/// models, and the namespace of the records' keys.
public enum QoderEdition: String, CaseIterable, Sendable {
    case international
    case china

    public var defaultPath: String {
        switch self {
        case .international: return "~/Library/Application Support/Qoder/SharedClientCache/cache/db/local.db"
        case .china: return "~/Library/Application Support/QoderCN/SharedClientCache/cache/db/local.db"
        }
    }

    /// The app bundle whose strings map model aliases to names. The two editions map some aliases
    /// differently (gm51model is GLM-5.2 in Qoder, GLM-5.1 in Qoder CN).
    public var appBundleNames: [String] {
        switch self {
        case .international: return ["Qoder.app"]
        case .china: return ["Qoder CN.app"]
        }
    }

    /// Qoder CN was a tool of its own (`QoderCN`) before the editions were merged. Its records keep that key namespace,
    /// so the rows stored then — here, in backups and on other Macs — stay the same records.
    public var keyNamespace: String {
        switch self {
        case .international: return ToolKind.qoder.rawValue
        case .china: return "QoderCN"
        }
    }

    /// `apiKeyHash` of a record whose model info names no provider, which tells the editions apart.
    public var localIdentity: String {
        switch self {
        case .international: return "local-qoder"
        case .china: return "local-qodercn"
        }
    }

    /// The edition a database belongs to: Qoder CN keeps its data in a `QoderCN` folder.
    public static func of(path: String) -> QoderEdition {
        path.contains("QoderCN") ? .china : .international
    }
}

/// Reads Qoder (Alibaba's AI IDE) token usage from each edition's local SQLite cache, by default
/// `~/Library/Application Support/Qoder/SharedClientCache/cache/db/local.db` and the same path under
/// `QoderCN` (see `QoderEdition`). Each row of the `chat_message` table is one message; usage is a
/// JSON blob in `token_info` and the model in `model_info` (also JSON, or a bare model string).
/// Opened read-only.
///
/// NOTE: this database lives under a *cache* directory and the exact `token_info` schema has not yet
/// been confirmed against real data (the table is empty until Qoder is actually used), so the parser
/// in `LocalUsageParser.parseQoderMessageRow` is intentionally lenient — it accepts flat or nested
/// usage shapes and the usual snake/camel-case field names. Re-verify the field mapping once real
/// rows exist.
public struct QoderSQLiteUsageAdapter: UsageAdapter {
    public let id = "qoder-sqlite"
    public let tool: ToolKind = .qoder
    public let displayName = "Qoder SQLite"
    public let capabilities: AdapterCapabilities = [.supportsLocalLogs, .supportsCostEstimation]
    private let defaultPaths: [String]
    private let incrementalLookbackSeconds: Double = 24 * 60 * 60
    /// Injection point for tests: when set, used verbatim instead of probing the app bundles.
    private let modelAliasOverride: [String: String]?

    /// Reads both editions' databases by default.
    public init(
        defaultPaths: [String] = QoderEdition.allCases.map(\.defaultPath),
        modelAliasOverride: [String: String]? = nil
    ) {
        self.defaultPaths = defaultPaths
        self.modelAliasOverride = modelAliasOverride
    }

    public func refresh(source: UsageSource, pricing: [ModelPricing], cursorStore: UsageCursorStore? = nil, fullScan: Bool = false) async throws -> [UsageRecord] {
        guard source.isEnabled else { throw AdapterError.sourceDisabled }
        let paths = FileDiscovery.expand(paths: source.localLogPath.isEmpty ? defaultPaths : [source.localLogPath])
        var all: [UsageRecord] = []
        for path in paths {
            let since = fullScan ? nil : cursorStore?.refreshCursor(source: tool, rawSource: path)
            let effectiveSince = since.map { max(0, $0 - incrementalLookbackSeconds) }
            let records = readMessages(path: path, pricing: pricing, since: effectiveSince)
            all.append(contentsOf: records)
            if let maxTimestamp = records.map(\.timestamp.timeIntervalSince1970).max() {
                cursorStore?.setRefreshCursor(source: tool, rawSource: path, position: maxTimestamp)
            } else if fullScan {
                cursorStore?.setRefreshCursor(source: tool, rawSource: path, position: Date().timeIntervalSince1970)
            }
        }
        return all
    }

    private func readMessages(path: String, pricing: [ModelPricing], since: Double?) -> [UsageRecord] {
        guard let db = ReadOnlySQLite.open(path) else { return [] }
        defer { sqlite3_close(db) }

        // Qoder leaves chat_message.model_info empty; the real model lives in chat_record.extra
        // (modelConfig.key, per request) and chat_session.preferred_model_info (per session). Build
        // lookup maps up front, tolerating either table being absent in some Qoder versions.
        let recordModels = modelMap(db: db, sql: "SELECT request_id, extra FROM chat_record", extract: Self.modelFromRecordExtra)
        let sessionModels = modelMap(db: db, sql: "SELECT session_id, preferred_model_info FROM chat_session", extract: Self.modelFromSessionInfo)
        // Map Qoder's short model aliases to human-readable names from the edition's app bundle (cached).
        let edition = QoderEdition.of(path: path)
        let modelAliases = modelAliasOverride ?? QoderModelCatalog.aliasMap(appBundleNames: edition.appBundleNames)

        var sql = """
        SELECT id, session_id, request_id, token_info, model_info, gmt_create
        FROM chat_message
        WHERE token_info IS NOT NULL AND token_info != ''
        """
        // gmt_create can be stored in seconds or milliseconds; compare against both forms of the
        // cursor (which is kept in seconds), mirroring the OpenCode adapter.
        if since != nil { sql += "\nAND ((gmt_create < 10000000000 AND gmt_create > ?) OR (gmt_create >= 10000000000 AND gmt_create > ?))" }
        sql += "\nORDER BY gmt_create ASC"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        if let since {
            sqlite3_bind_double(statement, 1, since)
            sqlite3_bind_double(statement, 2, since * 1000.0)
        }
        defer { sqlite3_finalize(statement) }

        var records: [UsageRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            // Skip rows without a stable id: a random UUID fallback would change the dedupe key on
            // every scan and re-insert the same row as a duplicate within the 24h lookback window.
            guard let id = columnText(statement, 0), !id.isEmpty else { continue }
            let sessionId = columnText(statement, 1) ?? "Qoder Local"
            let requestId = columnText(statement, 2)
            guard let tokenInfo = columnText(statement, 3) else { continue }
            let modelInfo = columnText(statement, 4)
            let gmtCreate = sqlite3_column_double(statement, 5)
            let fallbackModel = (requestId.flatMap { recordModels[$0] }) ?? sessionModels[sessionId]
            if let record = LocalUsageParser.parseQoderMessageRow(edition: edition, id: id, sessionId: sessionId, tokenInfo: tokenInfo, modelInfo: modelInfo, gmtCreate: gmtCreate, fallbackModel: fallbackModel, modelAliases: modelAliases, rawSource: "\(path):chat_message", pricing: pricing) {
                records.append(record)
            }
        }
        return records
    }

    /// Builds a `[key: model]` map from an auxiliary table, tolerating the table being absent
    /// (`sqlite3_prepare_v2` fails → empty map). First non-empty value per key wins.
    private func modelMap(db: OpaquePointer?, sql: String, extract: (String) -> String?) -> [String: String] {
        var map: [String: String] = [:]
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return map }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let key = columnText(stmt, 0), !key.isEmpty,
                  let raw = columnText(stmt, 1), let model = extract(raw) else { continue }
            if map[key] == nil { map[key] = model }
        }
        return map
    }

    /// chat_record.extra → modelConfig.key (e.g. "qmodel_latest").
    static func modelFromRecordExtra(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let modelConfig = obj["modelConfig"] as? [String: Any],
              let key = modelConfig["key"] as? String, !key.isEmpty else { return nil }
        return key
    }

    /// chat_session.preferred_model_info → preferred_model.
    static func modelFromSessionInfo(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = obj["preferred_model"] as? String, !model.isEmpty else { return nil }
        return model
    }

    private func columnText(_ statement: OpaquePointer?, _ index: Int32) -> String? {
        guard let text = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: text)
    }
}

/// Resolves Qoder's short model aliases (qmodel_latest, gm51model, kmodel, …) to the human-readable
/// names ("Qwen3.7-Max", "GLM-5.2", …). Those names are not in Qoder's database — they live in the
/// app bundle's NLS strings as `modelSelector.item.<alias>":"<name>"`. The mapping differs between
/// Qoder and Qoder CN and changes across app versions, so it is read from each app's bundle at
/// refresh time (cached by file modification date) rather than hardcoded. A missing app or
/// unreadable bundle yields an empty map, and callers then keep the raw alias.
public enum QoderModelCatalog {
    nonisolated(unsafe) private static var cache: [String: (mtime: TimeInterval, map: [String: String])] = [:]
    private static let lock = NSLock()

    /// The workbench bundle carrying the NLS strings, relative to an app bundle.
    private static let bundleRelativePath = "Contents/Resources/app/out/vs/workbench/workbench.desktop.main.js"

    /// Probes /Applications then ~/Applications for the first matching app and returns its alias map.
    public static func aliasMap(appBundleNames: [String]) -> [String: String] {
        let bases = ["/Applications", (NSHomeDirectory() as NSString).appendingPathComponent("Applications")]
        for name in appBundleNames {
            for base in bases {
                let js = "\(base)/\(name)/\(bundleRelativePath)"
                if FileManager.default.fileExists(atPath: js) { return cachedMap(jsPath: js) }
            }
        }
        return [:]
    }

    private static func cachedMap(jsPath: String) -> [String: String] {
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: jsPath)[.modificationDate]) as? Date)?.timeIntervalSince1970 ?? 0
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[jsPath], cached.mtime == mtime { return cached.map }
        let map = (try? String(contentsOfFile: jsPath, encoding: .utf8)).map(aliases(in:)) ?? [:]
        cache[jsPath] = (mtime, map)
        return map
    }

    /// Extracts `modelSelector.item.<alias>":"<name>"` pairs, ignoring the `.description` /
    /// `.markdownDescription` variants (the alias capture stops at the dot, so those never match).
    /// First value per alias wins (model names are language-neutral; only tier labels are localized).
    public static func aliases(in content: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(pattern: #"modelSelector\.item\.([A-Za-z0-9_-]+)":"([^"]+)""#) else { return [:] }
        let ns = content as NSString
        var map: [String: String] = [:]
        regex.enumerateMatches(in: content, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match, match.numberOfRanges == 3 else { return }
            let alias = ns.substring(with: match.range(at: 1))
            let name = ns.substring(with: match.range(at: 2))
            if map[alias] == nil, !name.isEmpty { map[alias] = name }
        }
        return map
    }
}
