import Foundation

/// How much conversation a Claude Code session carries, read from its transcript.
/// Long contexts make a session slower and more expensive and let early details blur,
/// so the card offers to compact once the size passes a threshold.
///
/// The size is shown in tokens, not as a share of the window: the transcript does not say
/// how large the session's window is (200k or 1M for the same model name).
enum ContextMeter {
    /// Tokens from which the hint appears. config.json "contextHint"; 0 turns it off.
    static let hintAt: Int = Config.current.contextHint ?? 120_000

    static func shouldHint(_ tokens: Int?) -> Bool {
        guard let tokens, hintAt > 0 else { return false }
        return tokens >= hintAt
    }

    /// "164k", "1.2M"
    static func label(_ tokens: Int) -> String {
        tokens >= 1_000_000 ? String(format: "%.1fM", Double(tokens) / 1_000_000) : "\(max(1, tokens / 1000))k"
    }

    /// The size of the context after the latest entry that tells it: the request size of
    /// the last reply of the main conversation, or the size a compaction left behind.
    static func tokens(in objects: [[String: Any]]) -> Int? {
        for obj in objects.reversed() {
            if obj["isSidechain"] as? Bool == true { continue }
            switch obj["type"] as? String {
            case "system" where obj["subtype"] as? String == "compact_boundary":
                return (obj["compactMetadata"] as? [String: Any])?["postTokens"] as? Int
            case "assistant":
                guard let usage = (obj["message"] as? [String: Any])?["usage"] as? [String: Any] else { continue }
                let n = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                    .reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
                if n > 0 { return n }
            default: continue
            }
        }
        return nil
    }

    /// Reads the end of a transcript. Nil if the path is not a transcript or says nothing.
    static func tokens(path: String?) -> Int? {
        guard let path, TranscriptReader.isTranscript(path), let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        let window: UInt64 = 400_000
        try? fh.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? fh.readToEnd() else { return nil }
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
        if size > window, !lines.isEmpty { lines.removeFirst() } // partial line
        return tokens(in: lines.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] })
    }
}
