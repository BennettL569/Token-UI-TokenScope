import Foundation

/// Kimi Code: the `kimi` CLI and the Kimi desktop app (`Kimi.app`), whose agent runs the same Kimi Code
/// runtime. Each keeps a home directory with one folder per session:
///
///     <home>/sessions/<workspace>/session_<id>/agents/<agent-id>/wire.jsonl
///
/// one append-only event log per agent (`main` and each subagent). The CLI's home is `~/.kimi-code`
/// (`$KIMI_CODE_HOME` overrides it); the desktop app's is
/// `~/Library/Application Support/kimi-desktop/daimon-share/daimon/runtime/kimi-code/home`, and a
/// stand-alone daemon's `~/.kimi/daimon/runtime/kimi-code/home`. Both are read as one tool;
/// `apiKeyHash` says which one a record came from.
///
/// Every finished model request — a turn's steps, context compaction, prompt prediction — appends a
/// `usage.record` line to its agent's log:
///
///     {"type":"usage.record","agentId":"main","model":"kimi-code/k3",
///      "usage":{"inputOther":634,"output":52,"inputCacheRead":1600,"inputCacheCreation":0},
///      "usageScope":"turn","time":1796769776550}
///
/// `inputOther` is the prompt without its cached part, so the four counts are TokenScope's disjoint
/// buckets. `model` is the alias from the config (`kimi-code/<model>` for the built-in provider); the
/// part after the last `/` is the model. Sessions imported from other tools carry no such lines.
///
/// `kimi fork` copies the parent's log, `usage.record` lines included, into the new session (and
/// marks the end of the copy with a `forked` line). Keys are therefore made from a line's content
/// (agent, time, model, tokens) and not from the session or path, so the copies are the parent's
/// records again and add nothing.
public enum KimiCodeUsage {
    /// The session log globs of every Kimi Code home.
    public static func defaultGlobPatterns(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var homes: [String] = []
        if let home = environment["KIMI_CODE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !home.isEmpty {
            homes.append((home as NSString).expandingTildeInPath)
        }
        homes += [
            "~/.kimi-code",
            "~/Library/Application Support/kimi-desktop/daimon-share/daimon/runtime/kimi-code/home",
            "~/.kimi/daimon/runtime/kimi-code/home"
        ]
        var seen = Set<String>()
        return homes.filter { seen.insert(($0 as NSString).expandingTildeInPath).inserted }.map { "\($0)/sessions/**/wire.jsonl" }
    }

    public static func parseWireLine(_ line: String, filePath: String, pricing: [ModelPricing]) -> UsageRecord? {
        guard LocalUsageParser.has(line, "usage.record") else { return nil }
        guard let data = line.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              LocalUsageParser.string(object["type"]) == "usage.record",
              let usage = object["usage"] as? [String: Any] else { return nil }
        let input = max(0, LocalUsageParser.int(usage["inputOther"]))
        let output = max(0, LocalUsageParser.int(usage["output"]))
        let cacheRead = max(0, LocalUsageParser.int(usage["inputCacheRead"]))
        let cacheWrite = max(0, LocalUsageParser.int(usage["inputCacheCreation"]))
        guard input + output + cacheRead + cacheWrite > 0 else { return nil }
        let time = LocalUsageParser.int(object["time"])
        guard time > 0 else { return nil }
        let alias = LocalUsageParser.string(object["model"]) ?? ""
        let agent = LocalUsageParser.string(object["agentId"]) ?? "main"
        let requestId = [agent, String(time), alias, String(input), String(output), String(cacheRead), String(cacheWrite)].joined(separator: "|")
        var record = UsageRecord(
            source: .kimiCode,
            accountId: sessionName(of: filePath) ?? "Kimi Code Local",
            apiKeyHash: filePath.contains("/daimon/runtime/kimi-code/") ? "kimi-desktop" : "kimi-cli",
            model: modelName(alias),
            timestamp: Date(timeIntervalSince1970: Double(time) / 1000),
            inputTokens: input,
            outputTokens: output,
            cacheTokens: cacheRead + cacheWrite,
            cacheCreationTokens: cacheWrite,
            requestId: requestId,
            rawSource: filePath
        )
        record.estimatedCost = PricingEngine.estimate(record: record, pricing: pricing)
        return record
    }

    /// `kimi-code/k3` → `k3`; "kimi" when the line names no model.
    public static func modelName(_ alias: String) -> String {
        let name = alias.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/").last.map(String.init) ?? ""
        return name.isEmpty ? "kimi" : name
    }

    /// The `session_<id>` folder a log belongs to.
    static func sessionName(of path: String) -> String? {
        path.split(separator: "/").last { $0.hasPrefix("session_") }.map(String.init)
    }
}
