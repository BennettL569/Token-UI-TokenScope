import Foundation

/// Pi, the `pi` coding agent (pi.dev, npm `@earendil-works/pi-coding-agent`). Every session is one
/// append-only JSONL file:
///
///     ~/.pi/agent/sessions/--<cwd with / as ->--/<timestamp>_<session-id>.jsonl
///
/// `$PI_CODING_AGENT_DIR` moves `~/.pi/agent`; `$PI_CODING_AGENT_SESSION_DIR`, or `sessionDir` in the
/// agent dir's `settings.json`, moves the sessions themselves (`sessionDirectories`). Not found: a
/// project's own `.pi/settings.json` `sessionDir`, a relative `sessionDir`, and `--session-dir` /
/// `--session <path>` outside these folders (the source's log path can be set by hand for those).
///
/// A file opens with a `session` header line, then one entry per line. These carry usage, in Pi's own
/// accounting (`AgentSession.getSessionStats`):
///  • `message` entries whose `message.role` is `assistant`: one model request. `message.model` is the
///    model Pi asked for, as its catalog names it (`claude-opus-5-5`, `gpt-6.2-sol`), `provider` the
///    provider it went through. When Anthropic answers with one of a model's allowed fallbacks, Pi
///    names it in `responseModel` and bills that model, so the record does too (`answeringModel`);
///  • `usage` entries: usage the conversation doesn't carry, such as cache warming (`kind`
///    `cache_warm`) or an extension's subagent, naming their own `provider` and `model`. Pi counts
///    every kind, and so does TokenScope. An extension whose subagent also keeps its own session
///    file under these folders is counted twice: the copy in the parent has its own time, so the
///    keys differ;
///  • `compaction` and `branch_summary` entries with a `usage`: the summary request. The entry names
///    neither model nor provider, so the record takes the session's at that point (the latest
///    `model_change` or reply; a local runtime's summaries then keep their $0). That is a best guess: a virtual model's `model_change` names the
///    virtual id, a model chosen with `--model` on resume writes no `model_change`, and an
///    extension's own summarizer isn't recorded;
///  • `message` entries whose role is `toolResult` with a `usage`: model calls a tool made itself
///    (codemode's `models.*`), possibly several models summed, so they are counted under "pi".
///
/// Pi's `usage` is already split into TokenScope's buckets: `input` is the prompt without its cached
/// part (pi-ai subtracts cache reads and writes for OpenAI-style providers), `output` includes
/// reasoning, and `cacheRead` / `cacheWrite` are separate. `cost.total` is Pi's own price for the
/// request (its model catalog, or the provider's reported cost); it is kept when positive. A zero is
/// kept for local runtimes (`localProviders`); otherwise it usually means a token plan or a custom
/// model without prices, and the cost is estimated.
///
/// `/fork`, `/clone`, `--fork` and a branch moved to a new session copy the parent's entries verbatim
/// into a new file, and Pi rewrites a file in place when it migrates an older session format (which
/// gives v1 entries their ids, and can shorten a v2 file). Keys are therefore made from an entry's
/// content (its time, model and tokens), never from the session, the path or the entry id, so copies
/// are the same records again, and the adapter rereads a rewritten file from the start.
public enum PiUsage {
    /// "pi": the model of usage whose model isn't known (tool calls, or a summary before any reply).
    public static let unknownModel = "pi"

    /// Providers that run models on this machine, whose zero cost is the real price: Pi's built-in
    /// `llama.cpp` provider, and the names its docs give Ollama and LM Studio in `models.json`.
    public static let localProviders: Set<String> = ["llama.cpp", "ollama", "lmstudio", "lm-studio"]

    /// Token counts above this are not usage but a damaged line (and could overflow a sum).
    static let maxTokens = 1 << 50

    /// The session log globs of every Pi session directory. Pi also lists project folders that are
    /// symbolic links, which a recursive scan doesn't enter, so each linked folder gets its own glob.
    public static func defaultGlobPatterns(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String] {
        sessionDirectories(environment: environment, home: home).flatMap { directory in
            ["\(directory)/**/*.jsonl"] + linkedFolders(in: directory).map { "\($0)/**/*.jsonl" }
        }
    }

    /// The entries of `directory` that are symbolic links to folders.
    static func linkedFolders(in directory: String) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
        return names.sorted().compactMap { name in
            let path = (directory as NSString).appendingPathComponent(name)
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil else { return nil }
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue ? path : nil
        }
    }

    /// Where Pi may keep sessions, without duplicates: `$PI_CODING_AGENT_SESSION_DIR`; then for each
    /// agent dir (`$PI_CODING_AGENT_DIR`, and always `~/.pi/agent`) the `sessionDir` of its
    /// `settings.json`, and its `sessions` folder. A path counts when it is absolute, `~`-relative or
    /// a `file://` URL, as Pi's `normalizePath` reads it; a relative one resolves against each
    /// project's working directory, which TokenScope doesn't know. A GUI app doesn't see the shell's
    /// variables, so the default folder is always included.
    public static func sessionDirectories(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String] {
        func absolute(_ raw: String) -> String? {
            var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.lowercased().hasPrefix("file://") {
                guard let url = URL(string: path), url.isFileURL else { return nil }
                path = url.path
            }
            if path == "~" { path = home }
            else if path.hasPrefix("~/") { path = (home as NSString).appendingPathComponent(String(path.dropFirst(2))) }
            return path.hasPrefix("/") ? path : nil
        }
        func variable(_ name: String) -> String? {
            environment[name].flatMap(absolute)
        }
        var directories: [String] = []
        if let sessions = variable("PI_CODING_AGENT_SESSION_DIR") { directories.append(sessions) }
        var agentDirectories: [String] = []
        if let agent = variable("PI_CODING_AGENT_DIR") { agentDirectories.append(agent) }
        agentDirectories.append((home as NSString).appendingPathComponent(".pi/agent"))
        for agent in agentDirectories {
            if let configured = configuredSessionDirectory(settingsPath: (agent as NSString).appendingPathComponent("settings.json")),
               let path = absolute(configured) {
                directories.append(path)
            }
            directories.append((agent as NSString).appendingPathComponent("sessions"))
        }
        var seen = Set<String>()
        return directories.filter { seen.insert(($0 as NSString).standardizingPath).inserted }
    }

    /// The `sessionDir` setting of a Pi `settings.json`, as written.
    static func configuredSessionDirectory(settingsPath: String) -> String? {
        guard let data = FileManager.default.contents(atPath: settingsPath),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let value = LocalUsageParser.string(object["sessionDir"])?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    /// One line of a session log. `context.model` carries the session's current provider and model
    /// (the latest `model_change` or reply) to the summaries, whose entries name neither; the
    /// adapter keeps it in the file's cursor, so an incremental read resumes with it.
    public static func parseLine(_ line: String, filePath: String, pricing: [ModelPricing], context: inout LocalJSONLUsageAdapter.LineContext) -> UsageRecord? {
        // Cheap gates before the JSON parse: usage is always a `"usage":` object, and model changes
        // are the only other lines that matter. Pi writes compact JSON (`JSON.stringify`).
        let carriesUsage = LocalUsageParser.has(line, "\"usage\":")
        guard carriesUsage || LocalUsageParser.has(line, "\"model_change\"") else { return nil }
        guard let data = line.data(using: .utf8),
              let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = LocalUsageParser.string(entry["type"]) else { return nil }
        let entryTime = LocalUsageParser.parseDate(LocalUsageParser.string(entry["timestamp"]))
        switch type {
        case "model_change":
            if let model = nonEmpty(entry["modelId"]) { carry(provider: nonEmpty(entry["provider"]), model: model, in: &context) }
            return nil
        case "message":
            guard let message = entry["message"] as? [String: Any] else { return nil }
            let time = milliseconds(message["timestamp"]) ?? entryTime.map(milliseconds)
            switch LocalUsageParser.string(message["role"]) {
            case "assistant":
                // The key keeps the requested model; the record names the model that answered.
                let model = nonEmpty(message["model"]) ?? nonEmpty(message["responseModel"])
                let provider = nonEmpty(message["provider"])
                if let model { carry(provider: provider, model: model, in: &context) }
                guard let usage = message["usage"] as? [String: Any] else { return nil }
                return record(usage: usage, time: time, model: answeringModel(message) ?? model ?? unknownModel, provider: provider,
                              key: ["assistant", provider ?? "", model ?? ""], filePath: filePath, pricing: pricing)
            case "toolResult":
                guard let usage = message["usage"] as? [String: Any] else { return nil }
                return record(usage: usage, time: time, model: unknownModel, provider: nil,
                              key: ["tool", nonEmpty(message["toolCallId"]) ?? ""], filePath: filePath, pricing: pricing)
            default:
                return nil
            }
        case "usage":
            guard let usage = entry["usage"] as? [String: Any] else { return nil }
            let model = nonEmpty(entry["model"])
            let provider = nonEmpty(entry["provider"])
            return record(usage: usage, time: entryTime.map(milliseconds), model: model ?? unknownModel, provider: provider,
                          key: ["usage", nonEmpty(entry["kind"]) ?? "", provider ?? "", model ?? ""], filePath: filePath, pricing: pricing)
        case "compaction", "branch_summary":
            guard let usage = entry["usage"] as? [String: Any] else { return nil }
            // The provider and model are carried state, so they stay out of the key: a full and an
            // incremental read of the same entry must give the same key.
            let session = sessionModel(context)
            return record(usage: usage, time: entryTime.map(milliseconds), model: session.model ?? unknownModel, provider: session.provider,
                          key: [type], filePath: filePath, pricing: pricing)
        default:
            return nil
        }
    }

    /// The session's provider and model as `parseLine` carries them in `context.model`:
    /// `<provider>\u{1F}<model>`, or the model alone when no provider was named.
    public static func sessionModel(_ context: LocalJSONLUsageAdapter.LineContext) -> (provider: String?, model: String?) {
        guard let value = context.model else { return (nil, nil) }
        guard let separator = value.firstIndex(of: carrySeparator) else { return (nil, value) }
        return (String(value[..<separator]), String(value[value.index(after: separator)...]))
    }

    private static let carrySeparator: Character = "\u{1F}"

    private static func carry(provider: String?, model: String, in context: inout LocalJSONLUsageAdapter.LineContext) {
        context.model = provider.map { "\($0)\(carrySeparator)\(model)" } ?? model
    }

    /// The fallback model that answered an Anthropic request, which Pi names in `responseModel` only
    /// then and bills at that model's price. Other APIs echo the provider's spelling of the requested
    /// model there (OpenAI-compatible ones), so it isn't used for them.
    private static func answeringModel(_ message: [String: Any]) -> String? {
        guard LocalUsageParser.string(message["api"]) == "anthropic-messages" else { return nil }
        return nonEmpty(message["responseModel"])
    }

    /// A record of one `usage` object; nil when it is all zero, implausibly large or has no time.
    /// `key` starts the request id, which goes on with the time and the four token counts.
    private static func record(usage: [String: Any], time: Int64?, model: String, provider: String?, key: [String], filePath: String, pricing: [ModelPricing]) -> UsageRecord? {
        let input = max(0, LocalUsageParser.int(usage["input"]))
        let output = max(0, LocalUsageParser.int(usage["output"]))
        let cacheRead = max(0, LocalUsageParser.int(usage["cacheRead"]))
        let cacheWrite = max(0, LocalUsageParser.int(usage["cacheWrite"]))
        guard input <= maxTokens, output <= maxTokens, cacheRead <= maxTokens, cacheWrite <= maxTokens,
              input + output + cacheRead + cacheWrite > 0, let time, time > 0 else { return nil }
        let requestId = (key + [String(time), String(input), String(output), String(cacheRead), String(cacheWrite)]).joined(separator: "|")
        var record = UsageRecord(
            source: .pi,
            accountId: sessionId(of: filePath) ?? "Pi Local",
            apiKeyHash: provider ?? "local-pi",
            model: model,
            timestamp: Date(timeIntervalSince1970: Double(time) / 1000),
            inputTokens: input,
            outputTokens: output,
            cacheTokens: cacheRead + cacheWrite,
            cacheCreationTokens: cacheWrite,
            requestId: requestId,
            rawSource: filePath
        )
        if let cost = (usage["cost"] as? [String: Any]).flatMap({ LocalUsageParser.decimal($0["total"]) }), cost > 0 {
            record.estimatedCost = cost
        } else if let provider, localProviders.contains(provider.lowercased()) {
            record.estimatedCost = 0
        } else {
            record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        }
        return record
    }

    /// The session id of a log named `<timestamp>_<session-id>.jsonl`.
    public static func sessionId(of path: String) -> String? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard !name.isEmpty else { return nil }
        guard let separator = name.firstIndex(of: "_") else { return name }
        let id = name[name.index(after: separator)...]
        return id.isEmpty ? name : String(id)
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = LocalUsageParser.string(value)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// A JSON number of milliseconds since 1970, before the year 10000 (not `true`, which
    /// Foundation also hands over as an NSNumber).
    private static func milliseconds(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let ms = number.doubleValue
        return ms.isFinite && ms > 0 && ms < 253_402_300_800_000 ? Int64(ms.rounded()) : nil
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}
