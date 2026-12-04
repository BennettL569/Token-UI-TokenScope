import Foundation

/// Codex forks: a forked session's log begins with a copy of its parent's history.
///
/// Forking a conversation, or spawning a subagent, writes the new session's log with the parent's
/// turns replayed into it — their `token_count` events included, stamped at the moment of the fork.
/// That usage is the parent's and is already counted from the parent's own log; counting it again
/// inflates the Codex totals of anyone who forks sessions or uses subagents.
///
/// Codex ids are UUIDv7s, whose first 48 bits are their creation time in milliseconds. A replayed
/// turn keeps the parent's `turn_id`, made before the fork, while the session's own id — which its
/// log's file name ends with — is made at the fork. So a turn whose id is older than its session is
/// a copy. That holds for user forks and subagents alike, and never for a session that isn't a fork.
public enum CodexFork {
    /// The creation time a UUIDv7 carries, in milliseconds since 1970; nil for anything else.
    public static func uuidV7Milliseconds(_ uuid: some StringProtocol) -> UInt64? {
        let chars = Array(uuid.utf8)
        guard chars.count == 36, chars[14] == UInt8(ascii: "7") else { return nil }
        var milliseconds: UInt64 = 0
        for (index, char) in chars.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                guard char == UInt8(ascii: "-") else { return nil }
                continue
            }
            guard let digit = hexValue(char) else { return nil }
            if index < 13 { milliseconds = milliseconds << 4 | UInt64(digit) }
        }
        return milliseconds
    }

    /// When the session a Codex log belongs to was created: the UUIDv7 that ends its file name,
    /// `rollout-<time>-<uuid>.jsonl` (also `.jsonl.zst`, or just the name, as request ids hold it).
    public static func sessionCreatedMilliseconds(logPath: String) -> UInt64? {
        var name = Substring(CodexDedupeKey.sessionFileName(logPath))
        if name.hasSuffix(".jsonl") { name = name.dropLast(6) }
        guard name.count >= 36 else { return nil }
        return uuidV7Milliseconds(name.suffix(36))
    }

    /// Whether turn `turnId` of the log at `logPath` is a copy of the parent session's turn.
    public static func isInheritedTurn(turnId: String?, logPath: String) -> Bool {
        guard let turnId, let turn = uuidV7Milliseconds(turnId),
              let session = sessionCreatedMilliseconds(logPath: logPath) else { return false }
        return turn < session
    }

    /// How long after its session's creation a stored copy can be stamped. The replay is written in
    /// milliseconds; a session's own first event follows a model call, seconds later.
    public static let copyWindow: TimeInterval = 2

    /// Stored Codex records that are copies of a parent's events, by dedupe key: the history collected
    /// before the parser skipped them. Their logs can't be re-read — many are gone, and Codex's move to
    /// its paginated format rewrote the rest — so this works from the records: a copy is stamped within
    /// `copyWindow` of its session's creation and repeats the token counts of an event that an older
    /// session recorded before that moment.
    public static func copiedRecordKeys(in records: [UsageRecord]) -> [String] {
        copiedKeys(records.filter { $0.source == .codeX }.map {
            Event(key: $0.dedupeKey, requestId: $0.requestId, timestamp: $0.timestamp.timeIntervalSince1970, input: $0.inputTokens, output: $0.outputTokens, cache: $0.cacheTokens)
        })
    }

    /// The records of a backup about to be imported that are copies of a parent's events, judged
    /// alongside the records already stored: a backup made before the parser skipped them (or by an
    /// older Windows exporter) would otherwise put back what `copiedRecordKeys` removed.
    public static func copiedRecordKeys(importing imported: [UsageBackup.Record], alongside stored: [UsageRecord]) -> Set<String> {
        let importedEvents = imported.filter { $0.source == ToolKind.codeX.rawValue }.map {
            Event(key: $0.dedupeKey, requestId: $0.requestId, timestamp: $0.timestamp, input: $0.inputTokens, output: $0.outputTokens, cache: $0.cacheTokens)
        }
        let importedKeys = Set(importedEvents.map(\.key))
        guard !importedKeys.isEmpty else { return [] }
        let storedEvents = stored.filter { $0.source == .codeX && !importedKeys.contains($0.dedupeKey) }.map {
            Event(key: $0.dedupeKey, requestId: $0.requestId, timestamp: $0.timestamp.timeIntervalSince1970, input: $0.inputTokens, output: $0.outputTokens, cache: $0.cacheTokens)
        }
        return Set(copiedKeys(importedEvents + storedEvents)).intersection(importedKeys)
    }

    struct Event {
        var key: String
        var requestId: String?
        var timestamp: TimeInterval
        var input: Int
        var output: Int
        var cache: Int
    }

    private struct Tokens: Hashable { var input: Int; var output: Int; var cache: Int }

    static func copiedKeys(_ events: [Event]) -> [String] {
        let codex = events.compactMap { event -> (event: Event, session: UInt64)? in
            guard let requestId = event.requestId,
                  let name = requestId.split(separator: "#", maxSplits: 1).first,
                  let session = sessionCreatedMilliseconds(logPath: String(name)) else { return nil }
            return (event, session)
        }
        var seen: [Tokens: [(session: UInt64, timestamp: TimeInterval)]] = [:]
        for (event, session) in codex {
            seen[Tokens(input: event.input, output: event.output, cache: event.cache), default: []].append((session, event.timestamp))
        }
        return codex.compactMap { event, session in
            let created = TimeInterval(session) / 1000
            guard event.timestamp >= created, event.timestamp < created + copyWindow else { return nil }
            let tokens = Tokens(input: event.input, output: event.output, cache: event.cache)
            let repeatsOlder = seen[tokens]?.contains { $0.session < session && $0.timestamp < created } == true
            return repeatsOlder ? event.key : nil
        }
    }

    private static func hexValue(_ char: UInt8) -> UInt8? {
        switch char {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return char - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return char - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return char - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
}
