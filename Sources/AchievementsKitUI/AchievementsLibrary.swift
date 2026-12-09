import Foundation
import Observation

/// What a launcher shows next to Play: each game's achievements and the player's unlocks, read at most every
/// `maxAge` (ten minutes) unless forced, with why the last read failed. `Key` is whatever the app shows
/// progress for: its `Game`, or a region when one game has a hash per region.
@Observable
@MainActor
public final class AchievementsLibrary<Key: Hashable> {
    public let store: AchievementsAccountStore
    public private(set) var progress: [Key: AchievementProgress] = [:]
    public private(set) var loading: Set<Key> = []
    /// Why the last read of a game failed; its last good progress stays in `progress`.
    public private(set) var failure: [Key: AchievementsError] = [:]
    /// The game whose list is open; `AchievementsSummaryRow` sets it, the app presents `AchievementsSheet`.
    public var shown: Key?
    /// False in test runs: `refresh` never asks retroachievements.org.
    public var fetches: Bool
    public let maxAge: TimeInterval

    @ObservationIgnored private let hash: (Key) -> String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var loaded: [Key: Loaded] = [:]

    private struct Loaded {
        let at: Date
        let username: String
        let hardcore: Bool
    }

    /// `hash` gives the ROM hash RetroAchievements knows a game by (see `ROMHash`).
    public init(store: AchievementsAccountStore, fetches: Bool = true, maxAge: TimeInterval = 600,
                now: @escaping () -> Date = Date.init, hash: @escaping (Key) -> String) {
        self.store = store
        self.fetches = fetches
        self.maxAge = maxAge
        self.now = now
        self.hash = hash
    }

    /// Reads a game's achievements and unlocks, at most every `maxAge` unless `force`. Signed out, it forgets
    /// everything it showed. Unlocks are softcore unless the account is set to hardcore.
    public func refresh(_ key: Key, force: Bool = false) async {
        guard let account = store.account else {
            progress = [:]
            failure = [:]
            loaded = [:]
            return
        }
        guard fetches, !loading.contains(key) else { return }
        if let last = loaded[key], last.username != account.username || last.hardcore != account.hardcore {
            // Another player, or the other mode: what's on screen isn't theirs.
            progress[key] = nil
            failure[key] = nil
            loaded[key] = nil
        }
        if !force, progress[key] != nil, let last = loaded[key], now().timeIntervalSince(last.at) < maxAge { return }
        loading.insert(key)
        defer { loading.remove(key) }
        do {
            let read = try await store.client.progress(hash: hash(key), account: account, hardcore: account.hardcore)
            guard store.account?.username == account.username else { return }
            progress[key] = read
            loaded[key] = Loaded(at: now(), username: account.username, hardcore: account.hardcore)
            failure[key] = nil
        } catch let error as AchievementsError {
            guard store.account?.username == account.username else { return }
            failure[key] = error
        } catch {
            // Cancelled: the view asking went away. The client throws only AchievementsError otherwise.
        }
    }

    /// Snapshots: signed in as `username` with made-up progress, nothing asked of the site. It keeps a sample
    /// token in the store's storage, so give the library a store made with test storage
    /// (`Keychain.inMemory` and a defaults suite of its own).
    public func showSample(_ sample: [Key: AchievementProgress], username: String = "Player") {
        try? store.keep(AchievementsAccount(username: username, token: "sample-token"))
        progress = sample
        failure = [:]
        let at = now()
        loaded = sample.mapValues { _ in Loaded(at: at, username: username, hardcore: store.hardcore) }
    }

    /// Signs out and forgets everything shown, as the self-test does after `showSample`.
    public func reset() {
        store.signOut()
        progress = [:]
        failure = [:]
        loaded = [:]
        shown = nil
    }
}

public extension AchievementProgress {
    /// The published set, unlocked ones first, each half in the set's order.
    var unlockedFirst: [Achievement] {
        published.filter(isUnlocked) + published.filter { !isUnlocked($0) }
    }

    /// Made-up progress for snapshots and previews: no RetroAchievements text or badges. Achievements are
    /// numbered from 1 in order.
    static func sample(title: String, gameID: Int = 0, achievements: [(title: String, description: String, points: Int)],
                       unlocked: Set<Int>) -> AchievementProgress {
        let items = achievements.enumerated().map { index, item in
            Achievement(id: index + 1, title: item.title, description: item.description, points: item.points, badgeName: "00000")
        }
        return AchievementProgress(game: AchievementSet(gameID: gameID, title: title, iconURL: nil, achievements: items),
                                   unlocked: unlocked)
    }
}
