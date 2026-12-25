import Foundation

/// What is new in a version, read from CHANGELOG.md inside the app. Updates install silently,
/// so the note after one is the only place where most people learn what changed.
enum News {
    static let page = URL(string: "https://github.com/sukramb/vassy/releases")!

    static var bundled: String {
        Bundle.main.url(forResource: "CHANGELOG", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    static func note(in changelog: String, after last: String, upTo current: String) -> String {
        let new = headlines(in: changelog, after: last, upTo: current).prefix(2)
        return new.isEmpty ? "Click to see what is new." : (new + ["Click to see everything."]).joined(separator: "\n")
    }

    /// The first paragraph below each `## version`, unless it is a list. Newest first, as in the file.
    static func headlines(in changelog: String, after last: String, upTo current: String) -> [String] {
        ("\n" + changelog).components(separatedBy: "\n## ").dropFirst().compactMap { section in
            let lines = section.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard isNewer(lines[0], than: last), !isNewer(lines[0], than: current) else { return nil }
            let text = lines.dropFirst().drop { $0.isEmpty }.prefix { !$0.isEmpty }.joined(separator: " ")
            return text.isEmpty || text.hasPrefix("- ") ? nil : text
        }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
