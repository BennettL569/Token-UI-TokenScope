import CryptoKit
import Darwin
import Foundation

/// WebDAV sync preferences. The password isn't here: it is kept in the Keychain.
public struct WebDAVSyncSettings: Codable, Equatable, Sendable {
    public var server = ""
    public var username = ""
    public var folder = "TokenScope"
    public var automatic = false
    public var interval: RefreshInterval = .oneHour

    /// The intervals offered for automatic sync; anything shorter would only burn through a cloud
    /// drive's traffic and request limits.
    public static let intervals: [RefreshInterval] = [.twentyFourHours, .twelveHours, .fiveHours, .threeHours, .oneHour, .thirtyMinutes, .tenMinutes, .fiveMinutes]

    public init() {}

    public var isConfigured: Bool { !server.isEmpty }
}

/// The name of one file in the sync folder: one week of one device's usage. The name alone tells a
/// device whether it has to download or upload anything, so an idle sync is a single listing.
public struct SyncFile: Hashable, Sendable {
    public static let week: Double = 604_800

    public var device: String
    /// Weeks since the Unix epoch, in UTC.
    public var week: Int
    /// Counts up each time the device replaces this week's file; the highest one is current.
    public var revision: Int
    /// `UsageSync.digest` of the records inside.
    public var digest: String
    /// The size it was uploaded with. A different size on the server means a cut-off upload.
    public var byteCount: Int

    public init(device: String, week: Int, revision: Int, digest: String, byteCount: Int) {
        self.device = device
        self.week = week
        self.revision = revision
        self.digest = digest
        self.byteCount = byteCount
    }

    public init?(name: String) {
        let pattern = /usage_([0-9a-f]+)_w(-?\d+)_r(\d+)_([0-9a-f]+)_(\d+)\.tokenscope/
        guard let match = name.wholeMatch(of: pattern), let week = Int(match.2), let revision = Int(match.3), let byteCount = Int(match.5) else { return nil }
        self.init(device: String(match.1), week: week, revision: revision, digest: String(match.4), byteCount: byteCount)
    }

    /// What a file covers: one device's week.
    var slot: String { Self.slot(device: device, week: week) }
    static func slot(device: String, week: Int) -> String { "\(device)/\(week)" }

    public var name: String { "usage_\(device)_w\(week)_r\(revision)_\(digest)_\(byteCount).tokenscope" }
}

/// Merges usage between Macs through a shared folder.
///
/// Every device publishes the records it collected itself, one file per week, and reads everyone
/// else's files; no device ever writes another's, so concurrent syncs can't overwrite each other.
/// Records read from another device are *mirrored*: they follow that device's published copy, and
/// this Mac's own records are never changed by a sync.
///
/// Older usage exists nowhere but in these databases and files (logs get deleted), so nothing may be
/// lost on the way:
///  • a device replaces one of its files only after reading that very file back into its database in
///    the same sync. After a clear, a reinstall or a restored database, the first sync therefore brings
///    this Mac's history back;
///  • a file is deleted only once the server lists its replacement complete;
///  • a record missing from a file means nothing. A mirrored record is deleted only when its device
///    retracts it by name (`retractedKeys`: duplicates a full rebuild found stale), after a snapshot;
///  • mirrored records their device doesn't publish (any more: a new server, a retired or reinstalled
///    Mac) are published by the devices that still hold them.
public struct UsageSync: Sendable {
    private let folder: SyncFolder
    private let repository: PersistentUsageRepository
    private let device: String

    public init(folder: SyncFolder, repository: PersistentUsageRepository, device: String = UsageSync.deviceID) {
        self.folder = folder
        self.repository = repository
        self.device = device
    }

    /// What `fetch` found on the server.
    public struct Incoming: Sendable {
        /// The highest revision among this device's files, complete or not, by week.
        var revisions: [Int: Int] = [:]
        /// The newest complete file of each device and week.
        var current: [SyncFile] = []
        var downloads: [(file: SyncFile, records: [UsageBackup.Record], retracted: [String])] = []
        /// Files that are damaged or come from a newer version. They are left alone.
        public var unreadable: [SyncFile] = []
        public var isEmpty: Bool { downloads.isEmpty }
    }

    public struct Outgoing: Sendable {
        var uploads: [(file: SyncFile, data: Data)] = []
    }

    /// What this device should publish for one week.
    private struct Week {
        var records: [UsageBackup.Record] = []
        var retracted: [String] = []
        var digest: String { UsageSync.digest(records, retracted: retracted) }
    }

    /// Downloads the other devices' files this database doesn't hold yet, and this device's own files
    /// that differ from the database. Changes nothing.
    public func fetch() async throws -> Incoming {
        var incoming = Incoming()
        let listed = try await listFiles()
        for (file, _) in listed where file.device == device {
            incoming.revisions[file.week] = max(file.revision, incoming.revisions[file.week] ?? 0)
        }
        incoming.current = Dictionary(grouping: listed.filter(\.complete).map(\.file), by: \.slot)
            .values.compactMap { $0.max { ($0.revision, $0.digest) < ($1.revision, $1.digest) } }
        let held = try repository.syncedFileNames()
        let weeks = try weeksToPublish(current: incoming.current)
        for file in incoming.current {
            if file.device == device ? weeks[file.week]?.digest == file.digest : held.contains(file.name) { continue }
            // Gone since the listing: its device just replaced it, and the next sync reads the new one.
            guard let data = try await folder.read(file.name) else { continue }
            if let backup = try? Self.decode(data, expecting: file) {
                incoming.downloads.append((file, backup.records, backup.retractedKeys ?? []))
            } else {
                incoming.unreadable.append(file)
            }
        }
        return incoming
    }

    /// Stores the downloaded records and works out what to publish. No other operation may write to
    /// the database meanwhile.
    public func merge(_ incoming: Incoming) throws -> Outgoing {
        var held = try repository.syncedFileNames()
        let knownDevices = Set(held.compactMap { SyncFile(name: $0)?.device })
        let retractedHere = Set(try repository.recordsForSync().retracted.map(\.key))
        // Like an import: a snapshot before another device's data first comes in, and before any deletion.
        let needsSnapshot = try incoming.downloads.contains { file, _, retracted in
            guard file.device != device else { return false }
            return try !knownDevices.contains(file.device) || (!retracted.isEmpty && !Set(retracted).isDisjoint(with: repository.mirroredRecords(device: file.device).keys))
        }
        if needsSnapshot, try !repository.allDedupeKeys().isEmpty { try SafetyBackups.create(of: repository, reason: "before-sync") }
        // Newest week first, so a record that moved to a later week is updated rather than found missing.
        for (file, records, retracted) in incoming.downloads.sorted(by: { $0.file.week > $1.file.week }) {
            if file.device == device {
                _ = try repository.importBackupRecords(records.filter { !retractedHere.contains($0.dedupeKey) })
                continue
            }
            let mirrored = try repository.mirroredRecords(device: file.device)
            let missing = Set(mirrored.filter { Self.week(of: $0.value) == file.week }.keys).subtracting(records.map(\.dedupeKey))
            try repository.mirrorRecords(records, device: file.device, adopting: missing.subtracting(retracted), deleting: Set(retracted).intersection(mirrored.keys))
            held.insert(file.name)
        }
        try repository.setSyncedFileNames(held.intersection(incoming.current.map(\.name)))

        var outgoing = Outgoing()
        let own = Dictionary(uniqueKeysWithValues: incoming.current.filter { $0.device == device }.map { ($0.week, $0) })
        let readBack = Set(incoming.downloads.map(\.file))
        for (week, content) in try weeksToPublish(current: incoming.current) {
            let digest = content.digest
            if let existing = own[week] {
                // Never replace a file that wasn't just read back; the next sync gets to it.
                if existing.digest == digest || !readBack.contains(existing) { continue }
            } else if content.records.isEmpty && content.retracted.isEmpty {
                continue
            }
            let data = try Self.encode(content.records, retracted: content.retracted)
            outgoing.uploads.append((SyncFile(device: device, week: week, revision: (incoming.revisions[week] ?? 0) + 1, digest: digest, byteCount: data.count), data))
        }
        outgoing.uploads.sort { $0.file.week > $1.file.week }
        return outgoing
    }

    /// Uploads the new files, then removes the ones they replace. Returns the number uploaded.
    public func publish(_ outgoing: Outgoing) async throws -> Int {
        guard !outgoing.uploads.isEmpty else { return 0 }
        for upload in outgoing.uploads { try await folder.write(upload.file.name, upload.data) }
        let own = try await listFiles().filter { $0.file.device == device }
        for (old, _) in own where own.contains(where: { $0.complete && $0.file.week == old.week && $0.file.revision > old.revision }) {
            // A leftover does no harm (the higher revision wins) and is retried after the next upload.
            try? await folder.delete(old.name)
        }
        return outgoing.uploads.count
    }

    private func listFiles() async throws -> [(file: SyncFile, complete: Bool)] {
        try await folder.list().compactMap { item in
            SyncFile(name: item.name).map { ($0, item.size == nil || item.size == $0.byteCount) }
        }
    }

    private func weeksToPublish(current: [SyncFile]) throws -> [Int: Week] {
        let published = Set(current.map(\.slot))
        let (records, retracted) = try repository.recordsForSync()
        // A week this device already has a file for is published even when nothing is left in it.
        var weeks = Dictionary(uniqueKeysWithValues: current.filter { $0.device == device }.map { ($0.week, Week()) })
        for (record, origin) in records {
            if let origin, published.contains(SyncFile.slot(device: origin, week: Self.week(of: record.timestamp))) { continue }
            weeks[Self.week(of: record.timestamp), default: Week()].records.append(record)
        }
        for (key, timestamp) in retracted { weeks[Self.week(of: timestamp), default: Week()].retracted.append(key) }
        return weeks
    }

    private static func week(of timestamp: Double) -> Int { Int((timestamp / SyncFile.week).rounded(.down)) }

    // MARK: - Files

    /// A stable fingerprint of a file's contents. `id` is left out: it changes on every re-parse.
    static func digest(_ records: [UsageBackup.Record], retracted: [String]) -> String {
        var hash = SHA256()
        for r in records {
            let fields = [r.dedupeKey, r.source, r.accountId, r.apiKeyHash, r.model, r.requestId ?? "\u{0}", r.rawSource,
                          "\(r.timestamp.bitPattern) \(r.inputTokens) \(r.outputTokens) \(r.cacheTokens) \(r.cacheCreationTokens) \(r.estimatedCost.bitPattern)"]
            hash.update(data: Data((fields.joined(separator: "\u{1}") + "\u{2}").utf8))
        }
        for key in retracted { hash.update(data: Data((key + "\u{3}").utf8)) }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// A compressed (raw DEFLATE) `UsageBackup` without settings. The records' random ids are dropped;
    /// they are a third of the compressed size and mean nothing on another Mac.
    static func encode(_ records: [UsageBackup.Record], retracted: [String]) throws -> Data {
        let anonymous = records.map { record in
            var copy = record
            copy.id = ""
            return copy
        }
        var backup = UsageBackup(exportedAt: Date(), appVersion: nil, records: anonymous, pricing: [], budgets: [])
        if !retracted.isEmpty { backup.retractedKeys = retracted }
        return try (BackupService.encode(backup) as NSData).compressed(using: .zlib) as Data
    }

    static func decode(_ data: Data, expecting file: SyncFile) throws -> UsageBackup {
        var backup = try BackupService.decode((data as NSData).decompressed(using: .zlib) as Data)
        guard digest(backup.records, retracted: backup.retractedKeys ?? []) == file.digest else { throw BackupError.notABackup }
        backup.records = backup.records.map { record in
            var copy = BackupImportPreview.normalized(record)
            copy.id = UUID().uuidString
            return copy
        }
        return backup
    }

    /// Identifies this Mac and user account. Derived from the hardware, not stored, so a second Mac
    /// set up from a copy of this one (Migration Assistant, Time Machine) gets an id of its own.
    public static let deviceID: String = {
        var uuid = [UInt8](repeating: 0, count: 16)
        var wait = timespec(tv_sec: 5, tv_nsec: 0)
        let host = gethostuuid(&uuid, &wait) == 0 ? UUID(uuid: uuid.withUnsafeBytes { $0.load(as: uuid_t.self) }).uuidString : ProcessInfo.processInfo.hostName
        return String(Dedupe.sha256("\(host)|\(NSHomeDirectory())").prefix(12))
    }()
}
