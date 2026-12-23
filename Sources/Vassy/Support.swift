import AppKit
import SwiftUI

/// Buy Me a Coffee link, and a one-time nudge once Vassy has sent enough answers.
/// The count stays in ~/.vassy/support.json. The page opens in the browser; nothing is sent back.
@MainActor
final class Support: ObservableObject {
    static let shared = Support()
    static let link = URL(string: "https://buymeacoffee.com/sukrambm")!
    static let threshold = 50

    /// True while the panel should show the nudge. Reloaded when the panel opens.
    @Published private(set) var nudgeVisible = false
    /// True while Today should suggest starring Vassy on GitHub.
    @Published private(set) var starVisible = false
    /// Set for a moment after the star went through, so the card can say thanks.
    @Published private(set) var starThanks = false
    private var starChecking = false

    private init() { refresh() }

    /// Hidden below the threshold. At or above it, shown until the nudge is dismissed.
    static func shouldNudge(answered: Int, nudgeClosed: Bool) -> Bool {
        answered >= threshold && !nudgeClosed
    }

    /// Reloads ~/.vassy/support.json. The panel calls this from show(), because the
    /// view stays alive while the panel is closed and would otherwise keep a stale flag.
    func refresh() {
        let s = SupportState.load()
        nudgeVisible = Self.shouldNudge(answered: s.answered, nudgeClosed: s.nudgeClosed)
        starVisible = Self.shouldSuggestStar(s, now: Date(), coffeeVisible: nudgeVisible)
        if Self.needsStarCheck(s, now: Date()) && !starChecking { checkStar() }
    }

    /// Asks gh once a day whether the user starred Vassy already, so the card never asks them twice.
    private func checkStar() {
        starChecking = true
        Task.detached {
            let starred = GitHubStar.isStarred()
            await MainActor.run {
                var s = SupportState.load()
                s.starCheckedAt = Date().timeIntervalSince1970
                if let starred { s.starred = starred }
                s.save()
                self.starChecking = false
                self.starVisible = Self.shouldSuggestStar(s, now: Date(), coffeeVisible: self.nudgeVisible)
            }
        }
    }

    /// The card's star button: star through gh, or open the page when that is not possible.
    /// Either way the card does not come back.
    func starFromCard() {
        var s = SupportState.load()
        s.starDone = true
        s.save()
        Task.detached {
            let ok = GitHubStar.star()
            await MainActor.run {
                if ok {
                    var s = SupportState.load()
                    s.starred = true
                    s.save()
                    self.starThanks = true
                    Task { try? await Task.sleep(for: .seconds(3)); self.starThanks = false; self.starVisible = false }
                } else {
                    NSWorkspace.shared.open(GitHubStar.page)
                    self.starVisible = false
                }
            }
        }
    }

    func starNotNow() {
        var s = SupportState.load()
        Self.notNow(&s, now: Date())
        s.save()
        starVisible = false
    }

    /// One answer that Terminal accepted.
    func recordSend() {
        var s = SupportState.load()
        s.answered += 1
        s.save()
        nudgeVisible = Self.shouldNudge(answered: s.answered, nudgeClosed: s.nudgeClosed)
    }

    /// The nudge's coffee button: open the page, then never show the nudge again.
    func openFromNudge() {
        NSWorkspace.shared.open(Self.link)
        dismiss()
    }

    func dismiss() {
        var s = SupportState.load()
        s.nudgeClosed = true
        s.save()
        nudgeVisible = false
    }
}

extension Support {
    static let starThreshold = 30
    static let starPause: TimeInterval = 30 * 86_400

    /// After real use, never next to the coffee nudge, never once starred, and not again soon after "Not now".
    nonisolated static func shouldSuggestStar(_ s: SupportState, now: Date, coffeeVisible: Bool) -> Bool {
        guard !coffeeVisible, s.answered >= starThreshold, s.starDone != true, s.starred != true else { return false }
        guard let later = s.starLaterAt else { return true }
        return now.timeIntervalSince1970 - later >= starPause
    }

    /// The first "Not now" pauses the suggestion, the second ends it.
    nonisolated static func notNow(_ s: inout SupportState, now: Date) {
        s.starLaterCount = (s.starLaterCount ?? 0) + 1
        s.starLaterAt = now.timeIntervalSince1970
        if s.starLaterCount! >= 2 { s.starDone = true }
    }

    /// gh is asked whether the user starred Vassy only when the card could show, at most once a day.
    nonisolated static func needsStarCheck(_ s: SupportState, now: Date) -> Bool {
        guard s.answered >= starThreshold, s.starDone != true, s.starred != true else { return false }
        guard let at = s.starCheckedAt else { return true }
        return now.timeIntervalSince1970 - at >= 86_400
    }
}

/// ~/.vassy/support.json, shaped as {"answered": Int, "nudgeClosed": Bool} plus the star fields,
/// which older files do not have.
struct SupportState: Codable {
    var answered: Int
    var nudgeClosed: Bool
    var starLaterAt: Double?       // s since 1970, the last "Not now"
    var starLaterCount: Int?
    var starDone: Bool?            // starred from the card, or asked to stop
    var starred: Bool?             // what gh said the last time it was asked
    var starCheckedAt: Double?     // s since 1970

    private static var file: URL { Paths.base.appendingPathComponent("support.json") }

    static func load() -> SupportState {
        guard let d = try? Data(contentsOf: file),
              let s = try? JSONDecoder().decode(SupportState.self, from: d) else {
            return SupportState(answered: 0, nudgeClosed: false)
        }
        return s
    }

    func save() {
        Paths.secure()
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.file, options: .atomic) }
    }
}

/// Today's suggestion to star Vassy on GitHub, shown once after real use (see Support.shouldSuggestStar).
struct StarCard: View {
    @ObservedObject var support: Support

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: support.starThanks ? "star.fill" : "star").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.waiting)
            if support.starThanks {
                Text("Thanks for the star!").fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enjoying Vassy?").fontWeight(.semibold)
                    Text("Vassy is free and open source. A star on GitHub helps other developers find it.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Star on GitHub") { support.starFromCard() }
                        .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Color.waiting).fixedSize()
                        .help("Stars sukramb/vassy with your GitHub CLI, or opens the page on GitHub")
                    Button("Not now") { support.starNotNow() }
                        .buttonStyle(.plain).foregroundStyle(.secondary).fixedSize()
                }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.waiting.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct SupportNudge: View {
    @ObservedObject var support: Support

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "cup.and.saucer.fill").foregroundStyle(Color.waiting)
            Text("Vassy is free. A coffee helps keep it maintained.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Buy me a coffee") { support.openFromNudge() }
                .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Color.waiting)
                .fixedSize()
                .help("Opens buymeacoffee.com")
            Button { support.dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .accessibilityLabel("Close")
            .help("Don't show this again")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.waiting.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
