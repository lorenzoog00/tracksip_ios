import Foundation

/// A short record, on this phone, of each step a photo post goes through, to find out why
/// a posted photo stayed "Posting…" (1.0.15): which step never ran, or whether the app
/// ended first. Ids, keys, states, counts and times only: never a photo, a name or a URL.
/// Each line is on disk before `log` returns, so the last one before a crash survives it.
/// The last `keep` lines are kept; the ones not sent yet go to the server with the warm-up
/// call (`FirebaseManager.sendPostTrace`). `enabled` turns all of it off in one line.
///
/// Off since 2026-12-02: 1.0.17's trace showed the cause (the feed's pending and posted rows
/// shared one id) and the fix working on a phone. Kept so it can be turned on again.
nonisolated enum PostTrace {
    static let enabled = false
    /// Lines kept on the phone.
    static let keep = 300
    /// The most sent in one call.
    static let maxSend = 8000

    private static let lock = NSLock()

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PostTrace", isDirectory: true)
    }
    private static var allFile: URL { folder.appendingPathComponent("trace.log") }
    private static var unsentFile: URL { folder.appendingPathComponent("unsent.log") }

    /// One line: the time in ms, the step, and what it found.
    static func log(_ step: String, _ details: String = "") {
        guard enabled else { return }
        let ms = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        let line = details.isEmpty ? "\(ms) \(step)" : "\(ms) \(step) \(details)"
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        append(line, to: allFile)
        append(line, to: unsentFile)
    }

    /// The oldest unsent lines, at most `maxSend` characters, and how many they are.
    static func unsent() -> (text: String, lines: Int)? {
        guard enabled else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let lines = read(unsentFile)
        guard !lines.isEmpty else { return nil }
        var picked: [String] = []
        var size = 0
        for line in lines {
            if size + line.count + 1 > maxSend, !picked.isEmpty { break }
            picked.append(line)
            size += line.count + 1
        }
        return (picked.joined(separator: "\n"), picked.count)
    }

    /// The server's answer to a send of `lines` lines: only one saying it logged them
    /// (`traced: true`) lets them go. A server that doesn't know traces answers without it,
    /// and the lines wait for the next try.
    static func handleAnswer(_ answer: [String: Any], lines count: Int) {
        guard answer["traced"] as? Bool == true else { return }
        markSent(lines: count)
    }

    /// The first `lines` unsent lines went through; lines logged meanwhile stay.
    static func markSent(lines count: Int) {
        lock.lock()
        defer { lock.unlock() }
        let lines = read(unsentFile)
        write(Array(lines.dropFirst(count)), to: unsentFile)
    }

    /// While off, the lines an earlier build kept go from the phone (at launch).
    static func removeLeftovers() {
        guard !enabled else { return }
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: folder)
    }

    /// The short form of an id or key for a line: its last characters.
    static func short(_ id: String) -> String {
        String(id.suffix(6))
    }

    // MARK: Files

    private static func append(_ line: String, to file: URL) {
        var lines = read(file)
        lines.append(line)
        write(Array(lines.suffix(keep)), to: file)
    }

    private static func read(_ file: URL) -> [String] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    private static func write(_ lines: [String], to file: URL) {
        let text = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
        try? Data(text.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
