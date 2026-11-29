import Foundation
import SQLite3

/// Reads Google Antigravity: both the desktop app (`Antigravity.app`) and the `agy` CLI.
///
/// The two share one agent backend and one on-disk format, differing only in the app-data directory
/// under `~/.gemini`: the desktop app writes `~/.gemini/antigravity/` and the CLI
/// `~/.gemini/antigravity-cli/`. Each conversation is its own SQLite database,
/// `<app-data>/conversations/<conversation-id>.db` (WAL mode: while the app runs, the newest rows are
/// still in the `-wal` file, which a normal read-only connection sees). Every model call the agent
/// makes is one row of its `gen_metadata` table, a serialized protobuf
/// `exa.cortex_pb.CortexStepGeneratorMetadata`:
///
///     CortexStepGeneratorMetadata { ChatModelMetadata chat_model = 1; repeated uint32 step_indices = 2;
///                                   string execution_id = 4; string error = 5; … }
///     ChatModelMetadata  { ModelUsageStats usage = 4; ChatStartMetadata chat_start_metadata = 9;
///                          repeated RetryInfo retry_infos = 17; string response_model = 19;
///                          repeated {string key = 1; string value = 2;} custom_metadata = 20;
///                          string model_display_name = 21; string response_model_full = 22; … }
///     ModelUsageStats    { uint64 input_tokens = 2; uint64 output_tokens = 3; uint64 cache_write_tokens = 4;
///                          uint64 cache_read_tokens = 5; string message_id = 7;
///                          uint64 thinking_output_tokens = 9; uint64 response_output_tokens = 10; … }
///     RetryInfo          { ModelUsageStats usage = 2; string error = 3; … }
///
/// (Field numbers come from the descriptors embedded in the Antigravity binaries; the blobs are
/// plain, uncompressed protobuf.) `input_tokens` is already the uncached input: on a turn that hits
/// Gemini's implicit cache, `input_tokens` + `cache_read_tokens` is the whole prompt (checked against
/// consecutive turns of a real conversation), so the counts map straight onto TokenScope's disjoint
/// buckets.
/// `output_tokens` already includes the thinking tokens (`thinking_output_tokens` +
/// `response_output_tokens`). The model is `response_model`, the API
/// name (`gemini-4-carbon`); the selector's thinking level (`-high`) is not part of it. Antigravity
/// records no money, so cost is always estimated.
///
/// Keys: `custom_metadata["request_id"]` (`<trajectory-id>-<n>`, set when the request is made, so a
/// row re-read after it was finished keeps its key) or else the response's `message_id`. A forked
/// conversation that copies its parent's rows copies those ids too, so the copies collapse onto the
/// parent's records. `retry_infos` lists every attempt, the successful one included (with the same
/// `message_id` as `usage`); only attempts with their own id and non-zero usage add a record.
///
/// Incremental sync keeps, per database, the first `gen_metadata.idx` still to read. The newest row is
/// always read again (it may be the call still in flight), and so is a trailing run of rows without
/// usage yet. The cursor also stores the file's size/mtime (and its `-wal`'s), so an unchanged
/// conversation isn't even opened, and the key of the row just before the cursor: if that row is no
/// longer the same (the conversation was rewound and re-grown), the database is read from the start.
public struct AntigravityUsageAdapter: UsageAdapter {
    public let id = "antigravity-conversations"
    public let tool: ToolKind = .antigravity
    public let displayName = "Antigravity Conversations"
    public let capabilities: AdapterCapabilities = [.supportsLocalLogs, .supportsCostEstimation]
    private let defaultRoots: [String]

    /// `~/.gemini`, where every Antigravity flavour keeps its app-data directory (`antigravity`,
    /// `antigravity-cli`, and whatever a future build names its own).
    public init(defaultRoots: [String] = ["~/.gemini"]) {
        self.defaultRoots = defaultRoots
    }

    public func refresh(source: UsageSource, pricing: [ModelPricing], cursorStore: UsageCursorStore? = nil, fullScan: Bool = false) async throws -> [UsageRecord] {
        guard source.isEnabled else { throw AdapterError.sourceDisabled }
        let databases = Self.discoverDatabases(roots: source.localLogPath.isEmpty ? defaultRoots : [source.localLogPath])
        var records: [UsageRecord] = []
        for path in databases {
            records.append(contentsOf: read(path: path, pricing: pricing, cursorStore: cursorStore, fullScan: fullScan))
        }
        return records
    }

    // MARK: - Discovery

    /// Every conversation database under `roots`. A root may be `~/.gemini` (each child directory's
    /// `conversations/`), one app-data directory, a `conversations` directory, or a database file.
    public static func discoverDatabases(roots: [String]) -> [String] {
        let fileManager = FileManager.default
        func isDirectory(_ path: String) -> Bool {
            var flag: ObjCBool = false
            return fileManager.fileExists(atPath: path, isDirectory: &flag) && flag.boolValue
        }
        func databases(inConversations directory: String) -> [String] {
            guard let names = try? fileManager.contentsOfDirectory(atPath: directory) else { return [] }
            return names.filter { $0.hasSuffix(".db") && !$0.hasPrefix(".") }.map { (directory as NSString).appendingPathComponent($0) }
        }
        var found = Set<String>()
        for raw in roots {
            let root = (raw as NSString).expandingTildeInPath
            guard fileManager.fileExists(atPath: root) else { continue }
            if !isDirectory(root) {
                if root.hasSuffix(".db") { found.insert(root) }
                continue
            }
            if (root as NSString).lastPathComponent == "conversations" {
                found.formUnion(databases(inConversations: root))
                continue
            }
            let own = (root as NSString).appendingPathComponent("conversations")
            if isDirectory(own) {
                found.formUnion(databases(inConversations: own))
                continue
            }
            guard let children = try? fileManager.contentsOfDirectory(atPath: root) else { continue }
            for child in children where !child.hasPrefix(".") {
                let conversations = ((root as NSString).appendingPathComponent(child) as NSString).appendingPathComponent("conversations")
                if isDirectory(conversations) { found.formUnion(databases(inConversations: conversations)) }
            }
        }
        return found.sorted()
    }

    // MARK: - Reading one conversation

    private func read(path: String, pricing: [ModelPricing], cursorStore: UsageCursorStore?, fullScan: Bool) -> [UsageRecord] {
        let signature = Self.fileSignature(path)
        let storedCursor = fullScan ? nil : cursorStore?.refreshCursor(source: tool, rawSource: path)
        let storedState = fullScan ? nil : CursorState(encoded: cursorStore?.refreshCursorModel(source: tool, rawSource: path))
        if storedCursor != nil, let storedState, storedState.signature == signature { return [] }

        guard let db = ReadOnlySQLite.open(path) else { return [] }
        defer { sqlite3_close(db) }

        let conversationId = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var start = max(0, Int64(storedCursor ?? 0))
        var lastKey = storedState?.lastKey ?? ""
        if start > 0, !lastKey.isEmpty, Self.keyOfRow(before: start, db: db, conversationId: conversationId) != lastKey {
            // The row the cursor was placed after is gone or different: rewound and re-grown.
            start = 0
            lastKey = ""
        }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT idx, data FROM gen_metadata WHERE idx >= ? ORDER BY idx", -1, &statement, nil) == SQLITE_OK else {
            sqlite3_finalize(statement)
            return []
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, start)

        let appDataDirectory = (((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let fallbackDate = Self.modificationDate(path) ?? Date()
        let steps = StepTimestamps(db: db)

        var rows: [(idx: Int64, key: String, settled: Bool)] = []
        var records: [UsageRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let idx = sqlite3_column_int64(statement, 0)
            let bytes = Self.columnBytes(statement, 1)
            guard let generation = Self.parseGeneration(bytes) else {
                // Not a generation we can read; don't hold the cursor back for it.
                rows.append((idx, "idx:\(idx)", true))
                continue
            }
            let key = generation.key ?? "\(conversationId):gen:\(idx)"
            rows.append((idx, key, generation.isSettled))
            let timestamp = generation.createdAt ?? generation.stepIndices.first.flatMap { steps.createdAt(step: $0) } ?? fallbackDate
            records.append(contentsOf: Self.records(
                for: generation, key: key, conversationId: conversationId, appDataDirectory: appDataDirectory,
                timestamp: timestamp, rawSource: path, pricing: pricing
            ))
        }

        var next = start
        if let last = rows.last {
            // The newest row is read again next time, and so is a trailing run of rows without usage
            // yet: calls that may still be running.
            next = last.idx
            var firstPending = rows.count
            while firstPending > 0, !rows[firstPending - 1].settled { firstPending -= 1 }
            if firstPending < rows.count { next = min(next, rows[firstPending].idx) }
            if let before = rows.last(where: { $0.idx < next }) { lastKey = before.key }
        }
        cursorStore?.setRefreshCursor(source: tool, rawSource: path, position: Double(next), model: CursorState(signature: signature, lastKey: lastKey).encoded)
        return records
    }

    /// The records one generation adds: its final usage, plus any separately identified attempt in
    /// `retry_infos` with usage of its own.
    static func records(for generation: Generation, key: String, conversationId: String, appDataDirectory: String, timestamp: Date, rawSource: String, pricing: [ModelPricing]) -> [UsageRecord] {
        let model = modelName(responseModel: generation.responseModel, responseModelFull: generation.responseModelFull, displayName: generation.displayName)
        func record(_ usage: Usage, requestId: String) -> UsageRecord {
            var record = UsageRecord(
                source: .antigravity,
                accountId: conversationId,
                apiKeyHash: appDataDirectory.isEmpty ? "antigravity" : appDataDirectory,
                model: model,
                timestamp: timestamp,
                inputTokens: usage.inputTokens,
                outputTokens: usage.outputTokens,
                cacheTokens: usage.cacheReadTokens + usage.cacheWriteTokens,
                cacheCreationTokens: usage.cacheWriteTokens,
                requestId: requestId,
                rawSource: rawSource
            )
            record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
            return record
        }
        var records: [UsageRecord] = []
        let finalMessageId = generation.usage?.messageId ?? ""
        if let usage = generation.usage, usage.hasTokens {
            records.append(record(usage, requestId: key))
        }
        var seen: Set<String> = finalMessageId.isEmpty ? [] : [finalMessageId]
        for attempt in generation.retryUsages where attempt.hasTokens && !attempt.messageId.isEmpty && !seen.contains(attempt.messageId) {
            seen.insert(attempt.messageId)
            records.append(record(attempt, requestId: "\(key):attempt:\(attempt.messageId)"))
        }
        return records
    }

    // MARK: - Model names

    /// The model a record is priced and shown under: the API name of the model that answered.
    /// `response_model` (`gemini-4-carbon`) first, then `response_model_full`, then the display name
    /// ("Gemini 4 Carbon (High)" → `gemini-4-carbon`). A selector id's thinking level
    /// (`gemini-4-carbon-high`, `claude-opus-5-5-low`) is dropped: it doesn't change the price.
    public static func modelName(responseModel: String?, responseModelFull: String?, displayName: String?) -> String {
        for candidate in [responseModel, responseModelFull] {
            if let name = normalizedModelId(candidate) { return name }
        }
        if let displayName {
            var text = displayName
            if let open = text.firstIndex(of: "(") { text = String(text[..<open]) }
            var slug = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
            if slug.hasPrefix("claude-") { slug = slug.replacingOccurrences(of: ".", with: "-") }
            if let name = normalizedModelId(slug) { return name }
        }
        return "antigravity"
    }

    private static let thinkingLevelSuffixes = ["-minimal", "-low", "-medium", "-high", "-xhigh", "-max"]

    private static func normalizedModelId(_ raw: String?) -> String? {
        guard var id = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty else { return nil }
        if let slash = id.lastIndex(of: "/") { id = String(id[id.index(after: slash)...]) } // models/…, publishers/…/models/…
        if let at = id.firstIndex(of: "@") { id = String(id[..<at]) }                      // Vertex `claude-…@20261001`
        if let suffix = thinkingLevelSuffixes.first(where: { id.hasSuffix($0) }), id.count > suffix.count {
            id = String(id.dropLast(suffix.count))
        }
        return id.isEmpty ? nil : id
    }

    // MARK: - Protobuf

    /// One `ModelUsageStats`.
    public struct Usage: Equatable, Sendable {
        public var inputTokens = 0
        public var outputTokens = 0
        public var cacheReadTokens = 0
        public var cacheWriteTokens = 0
        public var messageId = ""

        var hasTokens: Bool { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens > 0 }
    }

    /// The parts of one `CortexStepGeneratorMetadata` that matter here.
    public struct Generation: Equatable, Sendable {
        public var hasChatModel = false
        public var usage: Usage?
        public var retryUsages: [Usage] = []
        public var responseModel: String?
        public var responseModelFull: String?
        public var displayName: String?
        public var requestId: String?
        public var executionId: String?
        public var error: String?
        public var isInjected = false
        public var stepIndices: [Int64] = []
        public var createdAt: Date?

        /// `request_id`, else the response id; `nil` leaves the row's position as the key.
        var key: String? {
            if let requestId, !requestId.isEmpty { return "request:\(requestId)" }
            if let messageId = usage?.messageId, !messageId.isEmpty { return "message:\(messageId)" }
            return nil
        }

        /// Whether the row is final: it has usage, failed, or isn't a model call (an injected
        /// response). A model call without usage yet may still be running.
        var isSettled: Bool {
            !hasChatModel || isInjected || !(error ?? "").isEmpty || usage?.hasTokens == true
        }
    }

    /// Decodes one `gen_metadata.data` blob; `nil` when it isn't well-formed protobuf.
    public static func parseGeneration(_ bytes: [UInt8]) -> Generation? {
        var generation = Generation()
        let ok = ProtobufWire.forEachField(bytes, in: 0..<bytes.count) { field in
            switch (field.number, field.wireType) {
            case (1, .lengthDelimited):
                generation.hasChatModel = true
                return parseChatModel(bytes, field.range, into: &generation)
            case (2, .varint):
                generation.stepIndices.append(Int64(truncatingIfNeeded: field.value))
            case (2, .lengthDelimited):
                return ProtobufWire.forEachPackedVarint(bytes, in: field.range) { generation.stepIndices.append(Int64(truncatingIfNeeded: $0)) }
            case (4, .lengthDelimited):
                generation.executionId = ProtobufWire.string(bytes, field.range)
            case (5, .lengthDelimited):
                generation.error = ProtobufWire.string(bytes, field.range)
            case (7, .lengthDelimited):
                generation.isInjected = true
            default:
                break
            }
            return true
        }
        return ok ? generation : nil
    }

    private static func parseChatModel(_ bytes: [UInt8], _ range: Range<Int>, into generation: inout Generation) -> Bool {
        ProtobufWire.forEachField(bytes, in: range) { field in
            guard field.wireType == .lengthDelimited else { return true }
            switch field.number {
            case 4:
                guard let usage = parseUsage(bytes, field.range) else { return false }
                generation.usage = usage
            case 9: // ChatStartMetadata.created_at = 4
                return ProtobufWire.forEachField(bytes, in: field.range) { start in
                    if start.number == 4, start.wireType == .lengthDelimited { generation.createdAt = parseTimestamp(bytes, start.range) }
                    return true
                }
            case 17: // RetryInfo.usage = 2
                return ProtobufWire.forEachField(bytes, in: field.range) { retry in
                    if retry.number == 2, retry.wireType == .lengthDelimited, let usage = parseUsage(bytes, retry.range) {
                        generation.retryUsages.append(usage)
                    }
                    return true
                }
            case 19:
                generation.responseModel = ProtobufWire.string(bytes, field.range)
            case 20: // map<string, string> entry
                var key: String?
                var value: String?
                let ok = ProtobufWire.forEachField(bytes, in: field.range) { entry in
                    guard entry.wireType == .lengthDelimited else { return true }
                    if entry.number == 1 { key = ProtobufWire.string(bytes, entry.range) }
                    if entry.number == 2 { value = ProtobufWire.string(bytes, entry.range) }
                    return true
                }
                if ok, key == "request_id" { generation.requestId = value }
                return ok
            case 21:
                generation.displayName = ProtobufWire.string(bytes, field.range)
            case 22:
                generation.responseModelFull = ProtobufWire.string(bytes, field.range)
            default:
                break
            }
            return true
        }
    }

    private static func parseUsage(_ bytes: [UInt8], _ range: Range<Int>) -> Usage? {
        var input = 0, output = 0, cacheWrite = 0, cacheRead = 0, thinking = 0, response = 0
        var messageId = ""
        let ok = ProtobufWire.forEachField(bytes, in: range) { field in
            switch (field.number, field.wireType) {
            case (2, .varint): input = count(field.value)
            case (3, .varint): output = count(field.value)
            case (4, .varint): cacheWrite = count(field.value)
            case (5, .varint): cacheRead = count(field.value)
            case (7, .lengthDelimited): messageId = ProtobufWire.string(bytes, field.range) ?? ""
            case (9, .varint): thinking = count(field.value)
            case (10, .varint): response = count(field.value)
            default: break
            }
            return true
        }
        guard ok else { return nil }
        // `output_tokens` is thinking + response; take the parts' sum should a provider leave the
        // thinking out of it.
        let (parts, overflow) = thinking.addingReportingOverflow(response)
        return Usage(inputTokens: input, outputTokens: overflow ? output : max(output, parts), cacheReadTokens: cacheRead, cacheWriteTokens: cacheWrite, messageId: messageId)
    }

    /// A `google.protobuf.Timestamp`; `nil` outside 1970…5138.
    private static func parseTimestamp(_ bytes: [UInt8], _ range: Range<Int>) -> Date? {
        var seconds: UInt64 = 0
        var nanos: UInt64 = 0
        let ok = ProtobufWire.forEachField(bytes, in: range) { field in
            if field.wireType == .varint {
                if field.number == 1 { seconds = field.value }
                if field.number == 2 { nanos = field.value }
            }
            return true
        }
        guard ok, seconds > 0, seconds < 100_000_000_000, nanos < 1_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9)
    }

    /// A token count, capped so the sum of a record's counts can't overflow `Int`.
    private static func count(_ value: UInt64) -> Int {
        Int(min(value, 1 << 50))
    }

    // MARK: - SQLite helpers

    /// `created_at` of `steps` rows (`CortexStepMetadata.created_at = 1` in `steps.metadata`), for
    /// generations whose own `chat_start_metadata` carries no time.
    private final class StepTimestamps {
        private var statement: OpaquePointer?

        init(db: OpaquePointer?) {
            if sqlite3_prepare_v2(db, "SELECT metadata FROM steps WHERE idx = ?", -1, &statement, nil) != SQLITE_OK {
                sqlite3_finalize(statement)
                statement = nil
            }
        }

        deinit { sqlite3_finalize(statement) }

        func createdAt(step: Int64) -> Date? {
            guard let statement else { return nil }
            sqlite3_reset(statement)
            sqlite3_bind_int64(statement, 1, step)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            let bytes = AntigravityUsageAdapter.columnBytes(statement, 0)
            var date: Date?
            _ = ProtobufWire.forEachField(bytes, in: 0..<bytes.count) { field in
                if field.number == 1, field.wireType == .lengthDelimited { date = AntigravityUsageAdapter.parseTimestamp(bytes, field.range) }
                return date == nil
            }
            return date
        }
    }

    /// The key of the last generation before `idx`, or `nil` when there is none.
    private static func keyOfRow(before idx: Int64, db: OpaquePointer?, conversationId: String) -> String? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT idx, data FROM gen_metadata WHERE idx < ? ORDER BY idx DESC LIMIT 1", -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(statement, 1, idx)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let rowIdx = sqlite3_column_int64(statement, 0)
        guard let generation = parseGeneration(columnBytes(statement, 1)) else { return "idx:\(rowIdx)" }
        return generation.key ?? "\(conversationId):gen:\(rowIdx)"
    }

    private static func columnBytes(_ statement: OpaquePointer?, _ index: Int32) -> [UInt8] {
        let length = Int(sqlite3_column_bytes(statement, index))
        guard length > 0, let pointer = sqlite3_column_blob(statement, index) else { return [] }
        return Array(UnsafeRawBufferPointer(start: pointer, count: length))
    }

    /// Size and modification time of the database and its `-wal`: a change to either means new rows.
    static func fileSignature(_ path: String) -> String {
        func stamp(_ file: String) -> String {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file) else { return "-" }
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            return "\(size)@\(modified)"
        }
        return "\(stamp(path)),\(stamp(path + "-wal"))"
    }

    private static func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// What the cursor's `model` column holds: the file signature it was read at, and the key of the
    /// row just before the cursor.
    struct CursorState: Equatable {
        var signature: String
        var lastKey: String

        init(signature: String, lastKey: String) {
            self.signature = signature
            self.lastKey = lastKey
        }

        init?(encoded: String?) {
            guard let encoded, encoded.hasPrefix("v1|") else { return nil }
            let parts = encoded.dropFirst(3).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            signature = String(parts[0])
            lastKey = String(parts[1])
        }

        var encoded: String { "v1|\(signature)|\(lastKey)" }
    }
}

/// A minimal protobuf wire-format reader: enough to walk the fields of a message without a schema
/// or generated code. Malformed input (a truncated varint, a length past the end, a group or an
/// unknown wire type) stops the walk and reports failure; it never traps.
enum ProtobufWire {
    enum WireType: UInt64 {
        case varint = 0
        case fixed64 = 1
        case lengthDelimited = 2
        case fixed32 = 5
    }

    struct Field {
        var number: UInt64
        var wireType: WireType
        /// The value of a varint field (fixed fields: 0).
        var value: UInt64
        /// The payload of a length-delimited or fixed field (varint fields: empty).
        var range: Range<Int>
    }

    /// Calls `body` for each field in `bytes[range]` until it returns `false`. Returns whether every
    /// field was well-formed and `body` never returned `false`.
    @discardableResult
    static func forEachField(_ bytes: [UInt8], in range: Range<Int>, _ body: (Field) -> Bool) -> Bool {
        guard range.lowerBound >= 0, range.upperBound <= bytes.count else { return false }
        var position = range.lowerBound
        let end = range.upperBound
        while position < end {
            guard let tag = varint(bytes, &position, end: end) else { return false }
            let number = tag >> 3
            guard number > 0, let wireType = WireType(rawValue: tag & 7) else { return false }
            let field: Field
            switch wireType {
            case .varint:
                guard let value = varint(bytes, &position, end: end) else { return false }
                field = Field(number: number, wireType: wireType, value: value, range: position..<position)
            case .fixed64, .fixed32:
                let width = wireType == .fixed64 ? 8 : 4
                guard end - position >= width else { return false }
                field = Field(number: number, wireType: wireType, value: 0, range: position..<(position + width))
                position += width
            case .lengthDelimited:
                guard let length = varint(bytes, &position, end: end), length <= UInt64(end - position) else { return false }
                let payloadEnd = position + Int(length)
                field = Field(number: number, wireType: wireType, value: 0, range: position..<payloadEnd)
                position = payloadEnd
            }
            if !body(field) { return false }
        }
        return true
    }

    static func forEachPackedVarint(_ bytes: [UInt8], in range: Range<Int>, _ body: (UInt64) -> Void) -> Bool {
        var position = range.lowerBound
        while position < range.upperBound {
            guard let value = varint(bytes, &position, end: range.upperBound) else { return false }
            body(value)
        }
        return true
    }

    static func string(_ bytes: [UInt8], _ range: Range<Int>) -> String? {
        String(bytes: bytes[range], encoding: .utf8)
    }

    private static func varint(_ bytes: [UInt8], _ position: inout Int, end: Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while position < end, shift < 64 {
            let byte = bytes[position]
            position += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        return nil
    }
}
