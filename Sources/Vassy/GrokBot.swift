import AppKit
import Foundation

/// Grok Bot, the desktop app whose bots run on their own remote computers. It has no API,
/// so this is an experimental, opt-in bridge:
/// - Reading: the app keeps its bot list in a local cache (sand-client-persistence, the
///   "roster.last-roster" slice, schema 4). A bot shows up when it has messages the user has
///   not read, or when the cache marks it as waiting (`awaitingUserResponse`; in practice the
///   app keeps that state in memory only, so unread messages are the signal that works).
///   Message contents are not read. The format is the app's own and can change with any
///   update; then nothing is shown.
/// - Acting: only through the app's public links. `grokbot://app/v1/agent?id=` opens a bot,
///   `grokbot://app/v1/prompt?id=&text=` puts a reply into its message field. The user sends
///   it there; Vassy never sends anything to the bots or their servers.
enum GrokBot {
    struct Bot: Equatable {
        let id: String
        let name: String
        let title: String
        let reason: String?
        let since: Double      // ms since 1970: when it started waiting, or its latest activity
        var unread = 0
        var awaiting = false
    }

    static let defaultsKey = "grokBotEnabled"
    static var enabled: Bool {
        get {
            #if DEBUG
            if ProcessInfo.processInfo.environment["VASSY_TEST_BASE"] != nil { return true }
            #endif
            return UserDefaults.standard.bool(forKey: defaultsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }
    static var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anysphere.sand") != nil }

    static var cacheDir: URL {
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["VASSY_TEST_BASE"], dir.hasPrefix("/") {
            return URL(fileURLWithPath: dir).appendingPathComponent("grokbot-cache")
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Grok Bot/sand-client-persistence")
    }

    /// The session id Vassy uses for a bot (marks, notifications). Bot ids are UUIDs.
    static func sessionId(_ botId: String) -> String { "grokbot-" + botId }
    static func isBotId(_ id: String) -> Bool {
        id.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z"#, options: .regularExpression) != nil
    }

    /// Bots that wait for the user, from every account's cached roster. Empty when the app,
    /// the cache or a known schema is missing.
    static func waiting() -> [Bot] {
        let fm = FileManager.default
        var bots: [Bot] = []
        for url in (try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "blob" {
            guard let key = base32(url.deletingPathExtension().lastPathComponent), key.hasSuffix(".roster.last-roster"),
                  let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size < 5_000_000,
                  let data = try? Data(contentsOf: url) else { continue }
            bots += parse(data)
        }
        return bots
    }

    /// The bots with unread messages or `awaitingUserResponse` in one roster file.
    static func parse(_ data: Data) -> [Bot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["schemaVersion"] as? Int == 4,
              let rows = (root["value"] as? [String: Any])?["rows"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            let wait = row["awaitingUserResponse"] as? [String: Any]
            let unread = max((row["unreadCount"] as? NSNumber)?.intValue ?? 0, (row["unreadThreadCount"] as? NSNumber)?.intValue ?? 0)
            guard let id = row["id"] as? String, isBotId(id), wait != nil || unread > 0,
                  row["isRemovedFromSidebar"] as? Bool != true else { return nil }
            let since = (wait?["since"] as? NSNumber)?.doubleValue ?? (row["lastActivityAt"] as? NSNumber)?.doubleValue
                ?? Date().timeIntervalSince1970 * 1000
            let copy = (wait?["reasonCopy"] as? String) ?? (wait?["reason"] as? String).map(readable)
                ?? (unread == 1 ? "1 new message" : "\(unread) new messages")
            return Bot(id: id, name: short(row["name"] as? String, 60) ?? "Bot", title: short(row["title"] as? String, 80) ?? "",
                       reason: short(copy, 200), since: since, unread: unread, awaiting: wait != nil)
        }
    }

    /// "needs_approval" → "Needs approval".
    private static func readable(_ reason: String) -> String {
        let s = reason.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private static func short(_ s: String?, _ max: Int) -> String? {
        guard let s else { return nil }
        let t = String(Terminal.clean(s).prefix(max))
        return t.isEmpty ? nil : t
    }

    static func openURL(_ id: String) -> URL? {
        guard isBotId(id) else { return nil }
        var c = URLComponents(); c.scheme = "grokbot"; c.host = "app"; c.path = "/v1/agent"
        c.queryItems = [URLQueryItem(name: "id", value: id)]
        return c.url
    }

    /// The app takes at most 1000 characters and only fills them in; the user sends.
    static func promptURL(_ id: String, text: String) -> URL? {
        let line = String(Terminal.clean(text).prefix(1000))
        guard isBotId(id), !line.isEmpty else { return nil }
        var c = URLComponents(); c.scheme = "grokbot"; c.host = "app"; c.path = "/v1/prompt"
        c.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "text", value: line)]
        return c.url
    }

    /// File names of the cache are RFC 4648 base32, lower case, without padding.
    static func base32(_ s: String) -> String? {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var bits = 0, value = 0
        var out: [UInt8] = []
        for ch in s {
            guard let i = alphabet.firstIndex(of: ch) else { return nil }
            value = ((value << 5) | i) & 0xFFFF
            bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8((value >> bits) & 0xFF)) }
        }
        return String(bytes: out, encoding: .utf8)
    }
}
