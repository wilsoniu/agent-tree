import Foundation

/// Keep numeric telemetry only. The first read examines at most the final
/// 256 KiB. Normal polls read new bytes, and never retain transcript text.
final class UsageReader {
    static let keys = ["total","input","output","cached","reasoning","context","window","rate"]
    var changedIDs = Set<String>()

    private struct Sample {
        let time: Int64
        let delta: Int
    }

    private final class Entry {
        let path: String
        var tokenCount: Int64?
        var checked: Int64 = 0
        var fields: [String: Any] = [:]
        var recent: [Sample] = []
        var previous: Int?
        var inode: UInt64?
        var modified: Date?
        var cursor: UInt64 = 0
        var size: UInt64 = 0
        var active = true
        init(path: String) { self.path = path }

        func expire(at now: Int64) {
            recent.removeAll { $0.time <= now - 60_000 }
            if recent.isEmpty { fields.removeValue(forKey: "rate") }
            else { fields["rate"] = recent.reduce(0.0) { $0 + Double($1.delta) } / 60 }
        }
    }

    private let timestamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let secondTimestamp = ISO8601DateFormatter()
    private var cache = [String: Entry]()
    private let needle = Data("\"token_count\"".utf8)
    private var root: String?
    func clear() { cache.removeAll(); changedIDs.removeAll() }

    func read(id: String, home: URL, path: String, tokens: Int64?, created: Int64,
              now: Int64, active: Bool) -> [String: Any] {
        let entry: Entry
        if let old = cache[id], old.path == path {
            entry = old
        } else {
            entry = Entry(path: path)
            cache[id] = entry
        }
        let changed = tokens != entry.tokenCount
        let check = entry.checked == 0 || changed || active != entry.active ||
                    (active && (now < entry.checked || now - entry.checked >= 2_000))
        if check {
            entry.checked = now
            entry.active = active
            entry.tokenCount = tokens
            var loaded = false
            if !path.isEmpty, path.hasSuffix(".jsonl") {
                if root == nil { root = home.resolvingSymlinksInPath().path + "/" }
                let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
                if let root, url.path.hasPrefix(root) {
                    loaded = (try? populate(entry, url: url, created: created, now: now)) ?? false
                }
            }
            if let t = tokens, t > (entry.fields["total"] as? Int ?? 0) {
                // A state update may precede the matching usage event on disk.
                entry.fields = ["total": Int(t)]
                loaded = true
            }
            if loaded {
                entry.expire(at: now)
                changedIDs.insert(id)
            }
        }
        // Rates decay even if neither SQLite nor the file changed.
        if let oldest = entry.recent.first, oldest.time <= now - 60_000 {
            entry.expire(at: now)
            changedIDs.insert(id)
        }
        return entry.fields
    }

    private func populate(_ entry: Entry, url: URL, created: Int64, now: Int64) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.uint64Value else { return false }
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        let modified = attributes[.modificationDate] as? Date
        if entry.inode == inode && entry.size == size && entry.modified == modified { return false }
        let f = try FileHandle(forReadingFrom: url)
        defer { try? f.close() }
        let limit: UInt64 = 256 * 1024
        let append = inode == entry.inode && size > entry.size && size - entry.cursor <= limit
        let startOffset = append ? entry.cursor : (size > limit ? size - limit : 0)
        try f.seek(toOffset: startOffset)
        let data = try f.read(upToCount: Int(size - startOffset)) ?? Data()
        if !append {
            entry.previous = nil
            entry.recent.removeAll(keepingCapacity: true)
            entry.fields.removeAll(keepingCapacity: true)
        }
        entry.size = size
        entry.inode = inode
        entry.modified = modified
        // On a partial final line, revisit only that fragment on the next append.
        let boundary = data.lastIndex(of: 10).map { $0 + 1 } ?? 0
        entry.cursor = startOffset + UInt64(boundary)
        var offset = data.startIndex
        var last: [String: Any]?
        while offset < data.endIndex, let match = data.range(of: needle, in: offset..<data.endIndex) {
            offset = match.upperBound
            let start = data[max(data.startIndex, match.lowerBound - 240)..<match.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? data.startIndex
            let end = data[match.upperBound..<min(data.endIndex, match.upperBound + 32_768)].firstIndex(of: 10) ?? data.endIndex
            guard end - start <= 32_768, start != data.startIndex || append || startOffset == 0,
                  let line = try? JSONSerialization.jsonObject(with: data[start..<end]) as? [String: Any],
                  line["type"] as? String == "event_msg",
                  let p = line["payload"] as? [String: Any], p["type"] as? String == "token_count",
                  let info = p["info"] as? [String: Any], let date = line["timestamp"] as? String,
                  let time = timestamp.date(from: date) ?? secondTimestamp.date(from: date),
                  let usage = info["total_token_usage"] as? [String: Any],
                  let output = usage["output_tokens"] as? Int else { continue }
            let ms = Int64((time.timeIntervalSince1970 * 1000).rounded())
            guard ms >= created, ms <= max(now, Int64(Date().timeIntervalSince1970 * 1000)) else { continue }
            if end == data.endIndex { entry.cursor = startOffset + UInt64(end) }
            last = info
            let single = info["last_token_usage"] as? [String: Any]
            let delta = entry.previous.map { max(0, output - $0) } ?? (single?["output_tokens"] as? Int)
            if ms > now - 60_000, let delta {
                entry.recent.append(Sample(time: ms, delta: delta))
            }
            entry.previous = output
        }
        guard let info = last, let totals = info["total_token_usage"] as? [String: Any] else { return !append }
        for (key, source) in [("total","total_tokens"),("input","input_tokens"),("output","output_tokens"),
                              ("cached","cached_input_tokens"),("reasoning","reasoning_output_tokens")] {
            entry.fields[key] = totals[source] as? Int
        }
        entry.fields["context"] = (info["last_token_usage"] as? [String: Any])?["total_tokens"] as? Int
        entry.fields["window"] = info["model_context_window"] as? Int
        return true
    }
}
