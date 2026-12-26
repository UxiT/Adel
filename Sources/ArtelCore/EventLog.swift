import Foundation

public enum EventLog {
    public static func append(_ event: HookEvent, dir: URL = AppPaths.eventsDir) throws {
        let encoded = try JSONEncoder.artel.encode(event)
        try appendEncoded(encoded, sessionID: event.artelSessionID, dir: dir)
    }

    public static func appendEncoded(_ encodedJSON: Data, sessionID: String, dir: URL = AppPaths.eventsDir) throws {
        var line = Data(capacity: encodedJSON.count + 1)
        line.append(encodedJSON)
        line.append(0x0A)
        let url = dir.appendingPathComponent("\(sessionID).jsonl")
        var fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        if fd < 0 && errno == ENOENT {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        }
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        try line.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = write(fd, base.advanced(by: written), raw.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(.init(rawValue: errno) ?? .EIO)
                }
                if n == 0 { throw POSIXError(.EIO) }
                written += n
            }
        }
    }

    public static func read(sessionID: String, dir: URL = AppPaths.eventsDir) -> [HookEvent] {
        let url = dir.appendingPathComponent("\(sessionID).jsonl")
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder.artel
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(HookEvent.self, from: Data($0)) }
    }

    public static func read(sessionID: String, fromOffset offset: UInt64,
                            dir: URL = AppPaths.eventsDir) -> (events: [HookEvent], nextOffset: UInt64) {
        let url = dir.appendingPathComponent("\(sessionID).jsonl")
        guard let handle = try? FileHandle(forReadingFrom: url) else { return ([], 0) }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd() else { return ([], 0) }
        if fileSize == 0 { return ([], 0) }
        let startOffset: UInt64 = fileSize < offset ? 0 : offset
        if startOffset == fileSize { return ([], fileSize) }
        do {
            try handle.seek(toOffset: startOffset)
        } catch {
            return ([], startOffset)
        }
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return ([], startOffset) }
        guard let lastNewline = data.lastIndex(of: 0x0A) else {
            return ([], startOffset)
        }
        let endIdx = data.index(after: lastNewline)
        let consumed = UInt64(data.distance(from: data.startIndex, to: endIdx))
        let complete = data[data.startIndex..<endIdx]
        let decoder = JSONDecoder.artel
        let events = complete.split(separator: 0x0A).compactMap { try? decoder.decode(HookEvent.self, from: Data($0)) }
        return (events, startOffset + consumed)
    }

    public static func replay(sessionID: String, dir: URL = AppPaths.eventsDir,
                              deferPermissionRequest: Bool = false) -> SessionStatus? {
        let events = read(sessionID: sessionID, dir: dir)
        guard !events.isEmpty else { return nil }
        return events.reduce(SessionStatus(since: events[0].timestamp)) {
            $0.applying($1, deferPermissionRequest: deferPermissionRequest)
        }
    }

    public static func compact(sessionID: String, maxLines: Int = 2000, dir: URL = AppPaths.eventsDir) {
        let url = dir.appendingPathComponent("\(sessionID).jsonl")
        guard let data = try? Data(contentsOf: url) else { return }
        let lines = data.split(separator: 0x0A)
        guard lines.count > maxLines else { return }
        var out = Data()
        for line in lines.suffix(maxLines) { out.append(contentsOf: line); out.append(0x0A) }
        try? out.write(to: url, options: .atomic)
    }

    public static func compactIfNeeded(sessionID: String, maxLines: Int = 2000, maxBytes: UInt64 = 1_048_576,
                                       dir: URL = AppPaths.eventsDir) {
        let url = dir.appendingPathComponent("\(sessionID).jsonl")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value,
              size > maxBytes else { return }
        compact(sessionID: sessionID, maxLines: maxLines, dir: dir)
    }

    public static func remove(sessionID: String, dir: URL = AppPaths.eventsDir) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(sessionID).jsonl"))
    }
}
