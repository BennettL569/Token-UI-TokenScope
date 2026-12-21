import CoreServices
import Foundation

/// Strix (usestrix/strix, `strix-agent` on PyPI), the open-source AI penetration-testing agent. Every
/// scan writes a run folder under `strix_runs/` in the directory `strix` was started from:
///
///     <cwd>/strix_runs/<run-name>/strix.log      (and run.json, .state/, reports)
///
/// so runs have no fixed home. They are found in `~/strix_runs` and, through Spotlight, in every
/// folder named `strix_runs` and the one above every `strix.log` in a run folder of one
/// (`discoveredLogs`). A source's log path can name another file or folder by hand.
///
/// `strix.log` is the scan's Python log: always at DEBUG level (whatever `STRIX_DEBUG` says) and only
/// ever appended to (`--resume` continues the same file). Since Strix 1.7.0 every attempt against a
/// model provider writes one `llm_request` line from `strix.llm.request_log`, here wrapped:
///
///     2026-12-18 09:15:42.250 DEBUG   example-com_1a2b - strix.llm.request_log: llm_request
///       route=openai provider=openai upstream=- upstream_error=- model=openai/gpt-6.1-sol
///       host=api.openai.com outcome=success status=200 request_id=req_0001 response_id=- stream=1
///       duration_ms=5000 ttft_ms=4000 req_bytes=240000 res_bytes=2000 finish=- in=60000 out=250
///       cached=4000 cost=- agent=a1b2c3d4 attempt=0
///
/// (1.7.0 has no `upstream` / `upstream_error`). The time is local, to the millisecond; then the
/// level, the run, the agent bound to the log context and the logger. `in` is the whole prompt and
/// `cached` the part read from the cache — LiteLLM also counts an Anthropic cache write in `in`, and
/// the line doesn't say how much of it was one — and `out` includes reasoning. The lines of a run sum
/// to exactly the `llm_usage` Strix keeps in `run.json`, which has no times. A failed attempt carries
/// no tokens; a line that has some counts, whatever its `outcome`. Runs of Strix before 1.7.0 have no
/// such lines and aren't read.
///
/// `model` is LiteLLM's `provider/model` (`openrouter/z-ai/glm-5.3`); the record keeps the model, the
/// part after the last `/`, so it is priced like other tools' records of that model, and the provider
/// becomes its `apiKeyHash`. `cost` is LiteLLM's price for the request on its route (`-` on the
/// native OpenAI route): kept when positive. A local runtime (`localProviders`) costs $0; any other
/// request is estimated.
///
/// Keys are made from the line's content (run, agent, time, model, tokens, attempt and the provider's
/// request id), never from the path, so a run folder copied or moved elsewhere is the same records
/// again. A value is read up to the next `key=` word, so values with spaces (an OpenRouter upstream
/// such as `Google AI Studio`) and keys a later version adds don't break a line. A line counts only
/// once its newline is written: a line cut short could still parse, into the wrong record.
public enum StrixUsage {
    /// The model of a line that names none.
    public static let unknownModel = "strix"

    /// LiteLLM's providers for models that run on this machine, whose requests cost nothing.
    public static let localProviders: Set<String> = ["ollama", "ollama_chat", "lm_studio", "llamafile"]

    /// Token counts above this are not usage but a damaged line (and could overflow a sum).
    static let maxTokens = 1 << 50

    /// What starts a request line's message, right after the logger's name.
    static let marker = ": llm_request "

    public static func parseLogLine(_ line: String, filePath: String, pricing: [ModelPricing], timeZone: TimeZone = .current) -> UsageRecord? {
        guard LocalUsageParser.has(line, marker) else { return nil }
        // A log written on Windows ends its lines with CRLF.
        let line = line.hasSuffix("\r") ? String(line.dropLast()) : line
        guard let markerRange = line.range(of: marker) else { return nil }
        // `<date> <time>.<ms> <LEVEL> <run> <agent> <logger>`: no colon in it, so the marker isn't part
        // of a longer message that quotes a request line.
        let header = line[..<markerRange.lowerBound]
        let stamp = header.prefix(23)
        guard let timestamp = localTime(stamp, timeZone: timeZone), header.dropFirst(23).first == " ",
              !header.dropFirst(23).contains(":") else { return nil }
        let names = header.dropFirst(24).split(separator: " ")
        guard names.count >= 4, names[0].allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
        let run = names[1..<(names.count - 2)].joined(separator: " ")

        let fields = self.fields(of: line[markerRange.upperBound...])
        let promptText = fields["in"] ?? "-", outputText = fields["out"] ?? "-", cachedText = fields["cached"] ?? "-"
        let prompt = count(promptText), output = count(outputText)
        guard prompt != nil || output != nil else { return nil }
        let promptTokens = prompt ?? 0, outputTokens = output ?? 0
        guard promptTokens + outputTokens > 0,
              let agent = fields["agent"], !agent.isEmpty,
              let attempt = fields["attempt"], isDigits(attempt),
              let rawModel = fields["model"]?.trimmingCharacters(in: .whitespaces), !rawModel.isEmpty else { return nil }
        // Strix's own ledger reads no more cache than prompt.
        let cached = min(count(cachedText) ?? 0, promptTokens)
        let provider = providerName(field: fields["provider"], model: rawModel)

        let requestId = [run, agent, String(stamp), rawModel, promptText, outputText, cachedText, attempt, fields["request_id"] ?? "-"].joined(separator: "|")
        var record = UsageRecord(
            source: .strix,
            accountId: run.isEmpty || run == "-" ? runFolderName(of: filePath) : run,
            apiKeyHash: provider ?? "local-strix",
            model: modelName(rawModel),
            timestamp: timestamp,
            inputTokens: promptTokens - cached,
            outputTokens: outputTokens,
            cacheTokens: cached,
            requestId: requestId,
            rawSource: filePath
        )
        if let provider, localProviders.contains(provider) {
            record.estimatedCost = 0
        } else if let cost = fields["cost"].flatMap(price), cost > 0 {
            record.estimatedCost = cost
        } else {
            record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        }
        return record
    }

    /// The `key=value` pairs of a request line's message. A value runs until the next word that
    /// starts with a key (`[a-z_]+=`), so it may hold spaces. A failed attempt's line ends with
    /// `error=<type>: <message>`, free text that isn't read.
    static func fields(of message: Substring) -> [String: String] {
        var fields: [String: String] = [:]
        var key: String?
        var value = ""
        for word in message.split(separator: " ", omittingEmptySubsequences: false) {
            if let equals = word.firstIndex(of: "="), equals > word.startIndex,
               word[..<equals].utf8.allSatisfy({ ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x5F }) {
                if let key { fields[key] = value }
                let name = String(word[..<equals])
                if name == "error" { return fields }
                key = name
                value = String(word[word.index(after: equals)...])
            } else if key != nil {
                value += " " + word
            }
        }
        if let key { fields[key] = value }
        return fields
    }

    /// A token count as the line writes it: digits, at most `maxTokens`. `-` (not reported) is nil.
    static func count(_ text: String) -> Int? {
        guard isDigits(text), let value = Int(text), value <= maxTokens else { return nil }
        return value
    }

    /// LiteLLM's cost, `%.6f` dollars; nil for `-` or anything else.
    static func price(_ text: String) -> Decimal? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ isDigits($0) }) else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func isDigits<S: StringProtocol>(_ text: S) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// `2026-12-20 22:32:59.016` in `timeZone`; the line was written in the local time of its machine.
    static func localTime(_ text: Substring, timeZone: TimeZone) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count == 23, bytes[4] == 0x2D, bytes[7] == 0x2D, bytes[10] == 0x20,
              bytes[13] == 0x3A, bytes[16] == 0x3A, bytes[19] == 0x2E else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for byte in bytes[range] {
                guard byte >= 0x30, byte <= 0x39 else { return nil }
                value = value * 10 + Int(byte - 0x30)
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19),
              let millis = number(20..<23),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)) else { return nil }
        // Milliseconds over 1000, as the Windows exporter computes it, so both give the same Double.
        let seconds = Int(date.timeIntervalSince1970.rounded())
        return Date(timeIntervalSince1970: Double(seconds * 1000 + millis) / 1000)
    }

    /// `openrouter/z-ai/glm-5.3` → `glm-5.3`: LiteLLM's provider path dropped. `unknownModel` when
    /// nothing is left.
    public static func modelName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespaces).split(separator: "/").last.map(String.init) ?? unknownModel
    }

    /// The line's `provider`, else the provider part of its model; nil when neither names one.
    static func providerName(field: String?, model: String) -> String? {
        if let field = field?.trimmingCharacters(in: .whitespaces), !field.isEmpty, field != "-" { return field }
        guard let slash = model.firstIndex(of: "/"), slash > model.startIndex else { return nil }
        return String(model[..<slash])
    }

    /// The run folder a log sits in, which is named after the run.
    static func runFolderName(of path: String) -> String {
        ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
    }

    // MARK: - Finding runs

    /// The `strix.log` of every run found: in `~/strix_runs` and in each `strix_runs` folder
    /// Spotlight knows (`StrixSpotlight`).
    public static func discoveredLogs(home: String = NSHomeDirectory()) -> [String] {
        logs(inRunsFolders: [(home as NSString).appendingPathComponent("strix_runs")] + StrixSpotlight.shared.runsFolders())
    }

    /// `<folder>/<run>/strix.log` for every run of each `strix_runs` folder, without duplicates: a
    /// folder reached through a link and through its own path is read once, by the first path.
    public static func logs(inRunsFolders folders: [String]) -> [String] {
        var seen = Set<String>()
        var logs: [String] = []
        for folder in folders where seen.insert((folder as NSString).resolvingSymlinksInPath).inserted {
            guard let runs = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for run in runs.sorted() {
                let log = ((folder as NSString).appendingPathComponent(run) as NSString).appendingPathComponent("strix.log")
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: log, isDirectory: &isDirectory), !isDirectory.boolValue {
                    logs.append(log)
                }
            }
        }
        return logs
    }

    /// The logs a source's log path names by hand: the file itself, or every `strix.log` in or below
    /// the folder (a run, a `strix_runs` folder, or any folder above them).
    public static func logs(under path: String) -> [String] {
        let expanded = (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory) else { return [] }
        guard isDirectory.boolValue else { return [expanded] }
        return FileDiscovery.expand(paths: [(expanded as NSString).appendingPathComponent("strix.log"), expanded + "/**/strix.log"])
    }

    /// `strix_runs` folders from Spotlight's index: the folders of that name, and the one above each
    /// `strix.log` whose run folder is in one (a new folder may not be indexed yet).
    public static func runsFolders(fromSpotlightPaths paths: [String]) -> [String] {
        var folders: [String] = []
        var seen = Set<String>()
        for path in paths {
            let folder: String
            if (path as NSString).lastPathComponent == "strix.log" {
                let runs = ((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                guard (runs as NSString).lastPathComponent == "strix_runs" else { continue }
                folder = runs
            } else {
                folder = path
            }
            if seen.insert(folder).inserted { folders.append(folder) }
        }
        return folders.sorted()
    }
}

/// Spotlight's `strix_runs` folders, asked at most once a minute: a refresh can run every second.
final class StrixSpotlight: @unchecked Sendable {
    static let shared = StrixSpotlight()
    static let reuseSeconds: TimeInterval = 60

    private let lock = NSLock()
    private var answer: (folders: [String], time: Date)?

    func runsFolders(now: Date = Date()) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        if let answer, now.timeIntervalSince(answer.time) >= 0, now.timeIntervalSince(answer.time) < Self.reuseSeconds {
            return answer.folders
        }
        let folders = StrixUsage.runsFolders(fromSpotlightPaths: Self.query("kMDItemFSName == \"strix_runs\" || kMDItemFSName == \"strix.log\""))
            .filter { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
        answer = (folders, now)
        return folders
    }

    /// The paths of the items Spotlight's index holds for `predicate`, on every indexed volume.
    static func query(_ predicate: String) -> [String] {
        guard let query = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, nil, nil),
              MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        defer { MDQueryStop(query) }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let raw = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            return MDItemCopyAttribute(item, kMDItemPath) as? String
        }
    }
}

/// Strix's scan logs (`StrixUsage`), read with `LocalJSONLUsageAdapter`'s cursors. The runs are found
/// again on every pass, so a scan started in a new folder is read on the next refresh.
public struct StrixUsageAdapter: UsageAdapter {
    public let id = "strix-scan-logs"
    public let tool: ToolKind = .strix
    public let displayName = "Strix Scan Logs"
    public let capabilities: AdapterCapabilities = [.supportsLocalLogs, .supportsImport, .supportsCostEstimation]
    private let discoverLogs: @Sendable () -> [String]

    public init(discoverLogs: @escaping @Sendable () -> [String] = { StrixUsage.discoveredLogs() }) {
        self.discoverLogs = discoverLogs
    }

    public func refresh(source: UsageSource, pricing: [ModelPricing], cursorStore: UsageCursorStore? = nil, fullScan: Bool = false) async throws -> [UsageRecord] {
        try await scan(source: source, pricing: pricing, cursorStore: cursorStore, fullScan: fullScan).records
    }

    public func scan(source: UsageSource, pricing: [ModelPricing], cursorStore: UsageCursorStore?, fullScan: Bool) async throws -> AdapterScanResult {
        guard source.isEnabled else { throw AdapterError.sourceDisabled }
        let logs = source.localLogPath.isEmpty ? discoverLogs() : StrixUsage.logs(under: source.localLogPath)
        var listed = source
        listed.localLogPath = ""
        let reader = LocalJSONLUsageAdapter(
            tool: .strix,
            displayName: displayName,
            defaultGlobPatterns: logs,
            rereadsRewrittenFiles: true,
            readsOnlyEndedLines: true
        ) { line, path, pricing, _ in
            StrixUsage.parseLogLine(line, filePath: path, pricing: pricing)
        }
        return try await reader.scan(source: listed, pricing: pricing, cursorStore: cursorStore, fullScan: fullScan)
    }
}
