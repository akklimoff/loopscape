import Foundation
import os

/// Track → video mapping kept beside packs.json. Misses are remembered too, so a track with
/// no video costs one search instead of one per play; they lapse so a later release is found.
final class ClipStore {
    enum Entry: Equatable {
        case video(String)
        case none
    }

    static let missLifetime: TimeInterval = 30 * 24 * 3600

    private let file: URL
    private let now: () -> Date

    init(file: URL, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.now = now
    }

    /// With `similar` on, a miss from a search that did not look for a stand-in counts as
    /// unknown; with it off, so does a stand-in.
    func lookup(_ trackID: String, similar: Bool = false) -> Entry? {
        guard let record = load()[trackID] as? [String: Any] else { return nil }
        let soughtSimilar = record["similar"] as? Bool ?? false
        if let video = record["video"] {
            guard let id = video as? String, !id.isEmpty, similar || !soughtSimilar else { return nil }
            return .video(id)
        }
        guard soughtSimilar || !similar, let stamp = record["checked"] as? String,
              let checked = ISO8601DateFormatter().date(from: stamp) else { return nil }
        return now().timeIntervalSince(checked) < Self.missLifetime ? Entry.none : nil
    }

    /// A new record drops the old one's offset: it was measured against the old video.
    func record(_ entry: Entry, for trackID: String, similar: Bool = false) {
        var records = load()
        var record: [String: Any] = ["checked": ISO8601DateFormatter().string(from: now())]
        if case .video(let id) = entry { record["video"] = id }
        if similar { record["similar"] = true }
        records[trackID] = record
        save(records)
    }

    func forget(_ trackID: String) {
        var records = load()
        records[trackID] = nil
        save(records)
    }

    func offsets(for trackID: String) -> OffsetMap? {
        guard let record = load()[trackID] as? [String: Any], record["video"] is String else { return nil }
        if let points = record["offsets"] as? [[Double]] { return OffsetMap(stored: points) }
        if let single = (record["offset"] as? NSNumber)?.doubleValue { return OffsetMap(stored: single) }
        return nil
    }

    func recordOffsets(_ offsets: OffsetMap, for trackID: String) {
        var records = load()
        guard var record = records[trackID] as? [String: Any], record["video"] is String else { return }
        record["offset"] = nil
        record["offsets"] = offsets.stored
        records[trackID] = record
        save(records)
    }

    /// A slip in a hand edit makes the whole file unreadable. It is put aside for the user to
    /// mend rather than written over.
    private func putAsideIfDamaged() throws {
        guard let data = try? Data(contentsOf: file), !data.isEmpty,
              !((try? JSONSerialization.jsonObject(with: data)) is [String: Any]) else { return }
        let name = "\(file.deletingPathExtension().lastPathComponent)-damaged-\(Int(now().timeIntervalSince1970)).json"
        os_log("clip: %{public}@ is not valid JSON, kept as %{public}@", file.lastPathComponent, name)
        try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(name))
    }

    private func save(_ records: [String: Any]) {
        guard (try? putAsideIfDamaged()) != nil else { return }
        // A lost write costs one repeated search or measurement, so failures are not surfaced.
        guard let data = try? JSONSerialization.data(withJSONObject: records,
                                                     options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// Read afresh on every access: the file doubles as the manual override and the app runs
    /// for days, so an edit made meanwhile must take effect and must not be overwritten.
    /// Kept as raw JSON so an entry this version cannot read is written back untouched.
    private func load() -> [String: Any] {
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return root
    }
}
