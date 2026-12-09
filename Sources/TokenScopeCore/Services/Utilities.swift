import CryptoKit
import Foundation

public enum Dedupe {
    public static func makeKey(source: ToolKind, requestId: String?, timestamp: Date, model: String, inputTokens: Int, outputTokens: Int, cacheTokens: Int, rawSource: String) -> String {
        makeKey(namespace: source.rawValue, requestId: requestId, timestamp: timestamp, model: model, inputTokens: inputTokens, outputTokens: outputTokens, cacheTokens: cacheTokens, rawSource: rawSource)
    }

    /// The same key under a tool name other than the record's own: records of a tool merged into
    /// another one keep the keys they were stored under (see `QoderEdition.keyNamespace`).
    public static func makeKey(namespace: String, requestId: String?, timestamp: Date, model: String, inputTokens: Int, outputTokens: Int, cacheTokens: Int, rawSource: String) -> String {
        if let requestId, !requestId.isEmpty {
            return "\(namespace)::request::\(requestId)"
        }
        let payload = "\(timestamp.timeIntervalSince1970)|\(model)|\(inputTokens)|\(outputTokens)|\(cacheTokens)|\(namespace)|\(rawSource)"
        return "\(namespace)::fallback::\(sha256(payload))"
    }

    public static func sha256(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public enum Masking {
    public static func maskAPIKey(_ key: String) -> String {
        guard key.count > 8 else { return String(repeating: "•", count: max(4, key.count)) }
        let prefix = key.prefix(3)
        let suffix = key.suffix(4)
        return "\(prefix)-...\(suffix)"
    }
}

public enum DecimalFormatting {
    public static func currency(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value)
        return String(format: "$%.4f", number.doubleValue)
    }
}

/// How a record's time is shown: local time, 24-hour, the same in both languages.
public enum TimeFormatting {
    /// `2026-12-09 14:03:27`
    public static func full(_ date: Date) -> String { fullFormatter.formatter.string(from: date) }
    /// `12-09 14:03`
    public static func short(_ date: Date) -> String { shortFormatter.formatter.string(from: date) }

    // DateFormatter formats thread-safely, and allocating one per table row would not be cheap. Only
    // the macOS 26+ SDKs mark it Sendable, so it is held in a box that vouches for it: that compiles
    // without a warning on every SDK (`nonisolated(unsafe)` warns where the type is Sendable).
    private final class SharedFormatter: @unchecked Sendable {
        let formatter = DateFormatter()

        init(_ format: String) {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .autoupdatingCurrent
            formatter.dateFormat = format
        }
    }

    private static let fullFormatter = SharedFormatter("yyyy-MM-dd HH:mm:ss")
    private static let shortFormatter = SharedFormatter("MM-dd HH:mm")
}

/// How a model is named on screen. Tools spell one model differently: gateways put the provider in
/// front (`moonshotai/kimi-k2.6`), Qoder shows product names (`Kimi-K2.7-Code`), and Claude's ids use
/// dashes where gateways use dots (`anthropic/claude-opus-4.7` is `claude-opus-4-7`), and the Kimi
/// desktop app logs internal aliases (`k3d1-agent` is K3.1). The display name drops the provider
/// path, lowercases, gives Claude models their Anthropic id without a snapshot date and decodes Kimi
/// aliases, so one model reads — and groups — the same in every tool.
///
/// Records keep the name their log carries: dedupe keys and pricing rows are matched on it.
public enum ModelName {
    public static func display(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let slash = name.lastIndex(of: "/"), name.index(after: slash) < name.endIndex {
            name = String(name[name.index(after: slash)...])
        }
        name = name.lowercased()
        if name.hasPrefix("claude-") {
            name = claudeId(name)
        } else if let kimi = kimiAlias(name) {
            name = kimi
        }
        return name.isEmpty ? raw : name
    }

    /// The Kimi desktop app logs its models' internal aliases: a dot in the version is written `d`
    /// and the agent variant ends in `-agent` (its own model list shows `k3d1-agent` as "K3.1 Pro",
    /// `k2d8-preview` as "K2.8 Preview" and `k3-agent` as "K3"). Decodes the version and drops the
    /// mode, for any version: `k3d1-agent` → `k3.1`, `k2d8-preview` → `k2.8-preview`, `k3-agent` →
    /// `k3`, `k4d2-agent` → `k4.2`. Nil for every other name (`k3`, `k3-256k`, `kimi-k2.6`, …).
    private static func kimiAlias(_ name: String) -> String? {
        var segments = name.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        let index = segments.first == "kimi" ? 1 : 0
        guard index < segments.count, let version = kimiVersion(segments[index]) else { return nil }
        let hasAgentMode = segments.dropFirst(index + 1).contains("agent")
        guard version != segments[index] || hasAgentMode else { return nil }
        segments[index] = version
        return segments.enumerated()
            .filter { $0.offset <= index || $0.element != "agent" }
            .map(\.element)
            .joined(separator: "-")
    }

    /// `k3d1` → `k3.1`, `k3` → `k3`; nil unless the segment is `k`, digits, then any number of
    /// `d` + digits.
    private static func kimiVersion(_ segment: String) -> String? {
        guard segment.first == "k" else { return nil }
        let parts = segment.dropFirst().split(separator: "d", omittingEmptySubsequences: false)
        let isVersion = parts.allSatisfy { part in !part.isEmpty && part.allSatisfy { $0 >= "0" && $0 <= "9" } }
        return isVersion ? "k" + parts.joined(separator: ".") : nil
    }

    /// `claude-opus-4.7` → `claude-opus-4-7`; `claude-haiku-4-5-20251001` → `claude-haiku-4-5`.
    private static func claudeId(_ name: String) -> String {
        var parts = name.replacingOccurrences(of: ".", with: "-").split(separator: "-", omittingEmptySubsequences: false)
        if parts.count > 2, let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) {
            parts.removeLast()
        }
        return parts.joined(separator: "-")
    }
}
