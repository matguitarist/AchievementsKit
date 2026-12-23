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

    @ObservationIgnored private let hash: @MainActor (Key) async throws -> String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let diskCache: AchievementsDiskCache?
    @ObservationIgnored private var diskEntries: [String: AchievementsDiskCache.Entry] = [:]
    @ObservationIgnored private var diskCacheLoaded = false
    @ObservationIgnored private var loaded: [Key: Loaded] = [:]
    @ObservationIgnored private var generations: [Key: UInt64] = [:]
    @ObservationIgnored private var inFlight: [Key: InFlight] = [:]

    private struct Loaded {
        let at: Date
        let username: String
        let hardcore: Bool
    }

    private struct InFlight {
        let generation: UInt64
        let username: String
        let hardcore: Bool
        let task: Task<Void, Never>
    }

    /// `hash` gives the ROM hash RetroAchievements knows a game by (see `ROMHash`).
    public init(store: AchievementsAccountStore, fetches: Bool = true, maxAge: TimeInterval = 600,
                cacheURL: URL? = nil, now: @escaping () -> Date = Date.init, hash: @escaping (Key) -> String) {
        self.store = store
        self.fetches = fetches
        self.maxAge = maxAge
        self.diskCache = cacheURL.map(AchievementsDiskCache.init(url:))
        self.now = now
        self.hash = { key in hash(key) }
        observeSignOut()
    }

    /// `hash` computes the ROM hash asynchronously (for example with `ROMHash.md5(contentsOf:)`).
    @_disfavoredOverload
    public init(store: AchievementsAccountStore, fetches: Bool = true, maxAge: TimeInterval = 600,
                cacheURL: URL? = nil, now: @escaping () -> Date = Date.init,
                hash: @escaping @Sendable (Key) async throws -> String) where Key: Sendable {
        self.store = store
        self.fetches = fetches
        self.maxAge = maxAge
        self.diskCache = cacheURL.map(AchievementsDiskCache.init(url:))
        self.now = now
        self.hash = { key in try await hash(key) }
        observeSignOut()
    }

    private func observeSignOut() {
        store.addSignOutObserver(self) { [weak self] in
            self?.clearAll(clearDisk: true)
        }
    }

    /// Reads a game's achievements and unlocks, at most every `maxAge` unless `force`. Signed out, it forgets
    /// everything it showed. Unlocks are softcore unless the account is set to hardcore.
    public func refresh(_ key: Key, force: Bool = false) async {
        guard let account = store.account else {
            clearAll(clearDisk: false)
            return
        }
        guard fetches else { return }
        if let last = loaded[key], last.username != account.username || last.hardcore != account.hardcore {
            // Another player, or the other mode: what's on screen isn't theirs.
            progress[key] = nil
            failure[key] = nil
            loaded[key] = nil
        }
        if let current = inFlight[key] {
            let sameContext = current.username == account.username && current.hardcore == account.hardcore
            if !force && sameContext {
                await current.task.value
                return
            }
            // Either `force` was requested or the account / hardcore mode changed while in flight.
            current.task.cancel()
            inFlight[key] = nil
        }
        if !force, progress[key] != nil, let last = loaded[key],
           last.username == account.username, last.hardcore == account.hardcore,
           now().timeIntervalSince(last.at) < maxAge {
            return
        }

        let gen = (generations[key] ?? 0) &+ 1
        generations[key] = gen
        loading.insert(key)

        let task = Task { @MainActor in
            defer {
                if self.generations[key] == gen {
                    self.loading.remove(key)
                    self.inFlight[key] = nil
                }
            }
            do {
                await self.loadDiskCacheIfNeeded()
                try Task.checkCancellation()
                let romHash = try await self.hash(key)
                try Task.checkCancellation()

                let cacheKey = AchievementsDiskCache.key(username: account.username, hardcore: account.hardcore, hash: romHash)
                if !force, let cached = self.diskEntries[cacheKey] {
                    if self.now().timeIntervalSince(cached.at) < self.maxAge {
                        guard self.generations[key] == gen,
                              self.store.account?.username == account.username,
                              self.store.hardcore == account.hardcore else { return }
                        self.progress[key] = cached.progress
                        self.loaded[key] = Loaded(at: cached.at, username: account.username, hardcore: account.hardcore)
                        self.failure[key] = nil
                        return
                    } else if self.progress[key] == nil {
                        self.progress[key] = cached.progress
                    }
                }

                let read = try await self.store.client.progress(hash: romHash, account: account, hardcore: account.hardcore)
                try Task.checkCancellation()
                guard self.generations[key] == gen,
                      self.store.account?.username == account.username,
                      self.store.hardcore == account.hardcore else { return }
                let fetchedAt = self.now()
                self.progress[key] = read
                self.loaded[key] = Loaded(at: fetchedAt, username: account.username, hardcore: account.hardcore)
                self.failure[key] = nil
                await self.saveDiskEntry(key: cacheKey, entry: AchievementsDiskCache.Entry(at: fetchedAt, progress: read))
            } catch is CancellationError {
                // Cancelled: the view went away or a newer refresh took over.
            } catch let error as AchievementsError {
                guard self.generations[key] == gen,
                      self.store.account?.username == account.username,
                      self.store.hardcore == account.hardcore else { return }
                self.failure[key] = error
            } catch {
                guard !Task.isCancelled,
                      self.generations[key] == gen,
                      self.store.account?.username == account.username,
                      self.store.hardcore == account.hardcore else { return }
                self.failure[key] = .unknownGame
            }
        }
        inFlight[key] = InFlight(generation: gen, username: account.username, hardcore: account.hardcore, task: task)
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func loadDiskCacheIfNeeded() async {
        guard !diskCacheLoaded, let diskCache else {
            diskCacheLoaded = true
            return
        }
        let entries = await Task.detached { diskCache.loadAll() }.value
        guard !diskCacheLoaded else { return }
        diskEntries = entries
        diskCacheLoaded = true
    }

    private func saveDiskEntry(key: String, entry: AchievementsDiskCache.Entry) async {
        guard let diskCache else { return }
        diskEntries[key] = entry
        let snapshot = diskEntries
        await Task.detached { diskCache.saveAll(snapshot) }.value
    }

    private func clearAll(clearDisk: Bool) {
        for (key, item) in inFlight {
            generations[key] = (generations[key] ?? 0) &+ 1
            item.task.cancel()
        }
        inFlight = [:]
        loading = []
        progress = [:]
        failure = [:]
        loaded = [:]
        shown = nil
        if clearDisk {
            diskEntries = [:]
            diskCache?.clear()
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
        clearAll(clearDisk: true)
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
