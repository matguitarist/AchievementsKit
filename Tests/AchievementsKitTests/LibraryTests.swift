import FileKit
import Foundation
import os
import SwiftUI
import Testing
@testable import AchievementsKitUI

/// The launchers' achievements model, as Metroid Advance, Minish Cap, Oracle and Chrono Launcher Plus had it:
/// one progress per game (or region), read at most every ten minutes, failures kept per game.
@Suite @MainActor struct LibraryTests {
    enum Game: String, CaseIterable { case first, second }

    final class Clock { var now = Date(timeIntervalSince1970: 1_000_000) }

    actor Latch {
        private var entered = false
        private var enterWaiter: CheckedContinuation<Void, Never>?
        private var releaseWaiter: CheckedContinuation<Void, Never>?
        private var released = false

        func arriveAndWait() async {
            entered = true
            enterWaiter?.resume()
            enterWaiter = nil
            if !released {
                await withCheckedContinuation { releaseWaiter = $0 }
            }
        }

        func waitUntilArrived() async {
            if !entered {
                await withCheckedContinuation { enterWaiter = $0 }
            }
        }

        func release() {
            released = true
            releaseWaiter?.resume()
            releaseWaiter = nil
        }
    }

    static let answers = [
        "gameid": #"{"Success":true,"GameID":1234}"#,
        "patch": patchJSON,
        "unlocks": #"{"Success":true,"UserUnlocks":[1]}"#,
    ]

    func make(_ site: FakeSite, signedIn: Bool = true, fetches: Bool = true, cacheURL: URL? = nil, clock: Clock = Clock())
        -> AchievementsLibrary<Game> {
        let storage = AchievementsAccountStore.Storage(keychain: .inMemory(service: "LibraryTests.\(UUID().uuidString)"),
                                                       defaultsSuite: "LibraryTests.\(UUID().uuidString)")
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        if signedIn { try? store.keep(AchievementsAccount(username: "Player", token: "tok")) }
        return AchievementsLibrary(store: store, fetches: fetches, cacheURL: cacheURL, now: { clock.now }) { "hash-\($0.rawValue)" }
    }

    func requests(_ site: FakeSite, _ name: String) -> [[String: String]] {
        site.sent.map(FakeSite.fields).filter { $0["r"] == name }
    }

    @Test func readsAGamesProgressWithItsOwnHash() async {
        let site = FakeSite(Self.answers)
        let library = make(site)
        await library.refresh(.second)
        #expect(library.progress[.second]?.unlockedCount == 1 && library.progress[.first] == nil)
        #expect(requests(site, "gameid").map { $0["m"] } == ["hash-second"])
        #expect(requests(site, "unlocks").first?["h"] == "0")
        #expect(library.loading.isEmpty && library.failure.isEmpty)
    }

    @Test func readsAtMostEveryTenMinutesUnlessForced() async {
        let site = FakeSite(Self.answers)
        let clock = Clock()
        let library = make(site, clock: clock)
        await library.refresh(.first)
        clock.now += 599
        await library.refresh(.first)
        #expect(requests(site, "gameid").count == 1)
        await library.refresh(.first, force: true)
        #expect(requests(site, "gameid").count == 2)
        clock.now += 601
        await library.refresh(.first)
        #expect(requests(site, "gameid").count == 3)
    }

    @Test func signedOutAsksNothingAndForgetsWhatItShowedAndClearsShown() async {
        let site = FakeSite(Self.answers)
        let library = make(site)
        await library.refresh(.first)
        library.shown = .first
        library.store.signOut()
        #expect(library.shown == nil && library.progress.isEmpty && library.failure.isEmpty)
        site.clear()
        await library.refresh(.first, force: true)
        #expect(site.sent.isEmpty && library.progress.isEmpty && library.failure.isEmpty && library.shown == nil)
    }

    @Test func aTestRunNeverReachesTheSite() async {
        let site = FakeSite(Self.answers)
        let library = make(site, fetches: false)
        await library.refresh(.first, force: true)
        #expect(site.sent.isEmpty && library.progress.isEmpty)
    }

    @Test func aFailureIsKeptPerGameAndClearedByTheNextRead() async {
        let site = FakeSite(Self.answers)
        let library = make(site)
        await library.refresh(.first)
        site.answer("gameid", #"{"Success":true,"GameID":0}"#)
        await library.refresh(.first, force: true)
        await library.refresh(.second)
        #expect(library.failure == [.first: .unknownGame, .second: .unknownGame])
        // The last good read stays on screen.
        #expect(library.progress[.first] != nil)
        site.answer("gameid", #"{"Success":true,"GameID":1234}"#)
        await library.refresh(.first, force: true)
        #expect(library.failure == [.second: .unknownGame])
    }

    @Test func anotherPlayersProgressIsNeverShownFromTheCache() async {
        let site = FakeSite(Self.answers)
        let library = make(site)
        await library.refresh(.first)
        try? library.store.keep(AchievementsAccount(username: "Other", token: "t2"))
        site.answer("unlocks", #"{"Success":true,"UserUnlocks":[]}"#)
        await library.refresh(.first)
        #expect(library.progress[.first]?.unlockedCount == 0)
        #expect(requests(site, "unlocks").last?["u"] == "Other")
    }

    @Test func hardcoreToggleDuringInFlightRefreshDoesNotApplyStaleSoftcoreProgress() async {
        let softcoreLatch = Latch()
        let transport: RetroAchievementsClient.Transport = { request in
            let fields = FakeSite.fields(request)
            switch fields["r"] {
            case "gameid":
                return Data(#"{"Success":true,"GameID":1234}"#.utf8)
            case "patch":
                return Data(patchJSON.utf8)
            case "unlocks":
                if fields["h"] == "0" {
                    await softcoreLatch.arriveAndWait()
                    return Data(#"{"Success":true,"UserUnlocks":[1]}"#.utf8)
                }
                return Data(#"{"Success":true,"UserUnlocks":[1,2]}"#.utf8)
            default:
                return Data(#"{"Success":false,"Error":"unexpected"}"#.utf8)
            }
        }
        let storage = AchievementsAccountStore.Storage(keychain: .inMemory(service: "HardcoreRace.\(UUID().uuidString)"),
                                                       defaultsSuite: "HardcoreRace.\(UUID().uuidString)")
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: transport))
        try? store.keep(AchievementsAccount(username: "Player", token: "tok"))
        let library = AchievementsLibrary<Game>(store: store) { "hash-\($0.rawValue)" }

        let firstTask = Task { await library.refresh(.first) }
        await softcoreLatch.waitUntilArrived()

        // Toggle hardcore while softcore request is in flight, then refresh hardcore.
        store.hardcore = true
        await library.refresh(.first)
        #expect(library.progress[.first]?.unlocked == [1, 2])

        // Let the stale softcore request complete; it must not overwrite hardcore progress.
        await softcoreLatch.release()
        await firstTask.value
        #expect(library.progress[.first]?.unlocked == [1, 2])
        #expect(library.loading.isEmpty)
    }

    @Test func forceRefreshSupersedesInFlightRequest() async {
        let firstLatch = Latch()
        let unlocksCalls = OSAllocatedUnfairLock(initialState: 0)
        let transport: RetroAchievementsClient.Transport = { request in
            let fields = FakeSite.fields(request)
            switch fields["r"] {
            case "gameid":
                return Data(#"{"Success":true,"GameID":1234}"#.utf8)
            case "patch":
                return Data(patchJSON.utf8)
            case "unlocks":
                let call = unlocksCalls.withLock { count in
                    count += 1
                    return count
                }
                if call == 1 {
                    await firstLatch.arriveAndWait()
                    return Data(#"{"Success":true,"UserUnlocks":[1]}"#.utf8)
                }
                return Data(#"{"Success":true,"UserUnlocks":[1,2]}"#.utf8)
            default:
                return Data(#"{"Success":false,"Error":"unexpected"}"#.utf8)
            }
        }
        let storage = AchievementsAccountStore.Storage(keychain: .inMemory(service: "ForceRace.\(UUID().uuidString)"),
                                                       defaultsSuite: "ForceRace.\(UUID().uuidString)")
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: transport))
        try? store.keep(AchievementsAccount(username: "Player", token: "tok"))
        let library = AchievementsLibrary<Game>(store: store) { "hash-\($0.rawValue)" }

        let initialTask = Task { await library.refresh(.first) }
        await firstLatch.waitUntilArrived()

        // Force refresh while first load is in flight: must not be dropped and must win.
        await library.refresh(.first, force: true)
        #expect(library.progress[.first]?.unlocked == [1, 2])

        await firstLatch.release()
        await initialTask.value
        #expect(library.progress[.first]?.unlocked == [1, 2])
        #expect(library.loading.isEmpty)
    }

    @Test func supportsAsyncHashClosure() async {
        let site = FakeSite(Self.answers)
        let storage = AchievementsAccountStore.Storage(keychain: .inMemory(service: "AsyncHash.\(UUID().uuidString)"),
                                                       defaultsSuite: "AsyncHash.\(UUID().uuidString)")
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        try? store.keep(AchievementsAccount(username: "Player", token: "tok"))
        let library = AchievementsLibrary<Game>(store: store) { game in
            try await Task.sleep(for: .milliseconds(5))
            return "async-\(game.rawValue)"
        }
        await library.refresh(.first)
        #expect(library.progress[.first]?.unlockedCount == 1)
        #expect(requests(site, "gameid").map { $0["m"] } == ["async-first"])
    }

    @Test func optionalDiskCachePersistsAcrossLaunchesAndClearsOnSignOut() async {
        let cacheURL = FileManager.default.temporaryDirectory.appending(path: "ra-cache-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }
        let storage = AchievementsAccountStore.Storage(keychain: .inMemory(service: "DiskCache.\(UUID().uuidString)"),
                                                       defaultsSuite: "DiskCache.\(UUID().uuidString)")
        let clock = Clock()

        let site1 = FakeSite(Self.answers)
        let store1 = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site1.transport))
        try? store1.keep(AchievementsAccount(username: "Player", token: "tok"))
        let lib1 = AchievementsLibrary<Game>(store: store1, cacheURL: cacheURL, now: { clock.now }) { "hash-\($0.rawValue)" }
        await lib1.refresh(.first)
        #expect(requests(site1, "gameid").count == 1)

        // New library instance with same cacheURL serves fresh cache without hitting network.
        let site2 = FakeSite(Self.answers)
        let store2 = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site2.transport))
        let lib2 = AchievementsLibrary<Game>(store: store2, cacheURL: cacheURL, now: { clock.now }) { "hash-\($0.rawValue)" }
        await lib2.refresh(.first)
        #expect(lib2.progress[.first]?.unlockedCount == 1)
        #expect(site2.sent.isEmpty)

        // After maxAge expires, refreshes from site.
        clock.now += 601
        await lib2.refresh(.first)
        #expect(requests(site2, "gameid").count == 1)

        // Signing out wipes disk cache.
        store2.signOut()
        #expect(!FileManager.default.fileExists(atPath: cacheURL.path))
    }

    @Test func badgeImageLoaderSendsUserAgentAndCachesInMemory() async {
        // Minimal valid 1x1 PNG.
        let png = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
            0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
            0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
            0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
            0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
            0x42, 0x60, 0x82,
        ])
        let requests = OSAllocatedUnfairLock(initialState: [URLRequest]())
        let loader = BadgeImageLoader { request in
            requests.withLock { $0.append(request) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (png, response)
        }
        let url = URL(string: "https://media.retroachievements.org/Badge/11111.png")!
        let first = await loader.loadImage(from: url, userAgent: "Sample/1.0 AchievementsKit/0.1")
        let second = await loader.loadImage(from: url, userAgent: "Sample/1.0 AchievementsKit/0.1")
        #expect(first != nil && second != nil)
        let recorded = requests.withLock { $0 }
        #expect(recorded.count == 1)
        #expect(recorded.first?.value(forHTTPHeaderField: "User-Agent") == "Sample/1.0 AchievementsKit/0.1")
    }

    @Test func appearanceIsSendable() {
        var appearance = AchievementsAppearance.standard
        appearance.placeholder = { _, _ in .init(EmptyView()) }
        let sendable: any Sendable = appearance
        _ = sendable
    }

    @Test func snapshotsShowASampleAndResetSignsOut() async {
        let site = FakeSite(Self.answers)
        let library = make(site, signedIn: false, fetches: false)
        let sample = AchievementProgress.sample(title: "Sample", achievements: [("One", "Do one thing", 5), ("Two", "Do two", 10)],
                                                unlocked: [1])
        library.showSample([.first: sample, .second: sample])
        #expect(library.store.username == "Player" && library.progress[.second]?.unlockedPoints == 5)
        library.shown = .first
        library.reset()
        #expect(library.store.account == nil && library.progress.isEmpty && library.shown == nil)
        #expect(site.sent.isEmpty)
    }

    @Test func theListPutsUnlockedFirst() {
        let sample = AchievementProgress.sample(title: "S", achievements: [("A", "", 1), ("B", "", 2), ("C", "", 3)], unlocked: [2])
        #expect(sample.unlockedFirst.map(\.id) == [2, 1, 3])
    }

    @Test func everyStringHasItsFrench() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/AchievementsKitUI/Resources/Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try #require(catalog?["strings"] as? [String: [String: Any]])

        func hasFrenchTranslation(_ french: [String: Any]?) -> Bool {
            guard let french else { return false }
            if let value = (french["stringUnit"] as? [String: Any])?["value"] as? String, !value.isEmpty {
                if let subs = french["substitutions"] as? [String: [String: Any]] {
                    return subs.values.allSatisfy { sub in
                        let plural = (sub["variations"] as? [String: Any])?["plural"] as? [String: [String: Any]]
                        let one = (plural?["one"]?["stringUnit"] as? [String: Any])?["value"] as? String ?? ""
                        let other = (plural?["other"]?["stringUnit"] as? [String: Any])?["value"] as? String ?? ""
                        return !one.isEmpty && !other.isEmpty
                    }
                }
                return true
            }
            if let plural = (french["variations"] as? [String: Any])?["plural"] as? [String: [String: Any]] {
                let one = (plural["one"]?["stringUnit"] as? [String: Any])?["value"] as? String ?? ""
                let other = (plural["other"]?["stringUnit"] as? [String: Any])?["value"] as? String ?? ""
                return !one.isEmpty && !other.isEmpty
            }
            return false
        }

        let missing = strings.filter { _, entry in
            let french = (entry["localizations"] as? [String: Any])?["fr"] as? [String: Any]
            return !hasFrenchTranslation(french)
        }
        #expect(missing.isEmpty, "No French for \(missing.keys.sorted())")
        for key in AchievementsWords.catalogKeys { #expect(strings[key] != nil, "Not in the catalog: \(key)") }

        // Verify pluralization and locale override at runtime.
        let en = Locale(identifier: "en")
        let fr = Locale(identifier: "fr")
        let enBundle = Bundle.module.localizedBundle(for: en)
        let frBundle = Bundle.module.localizedBundle(for: fr)
        #expect(String(localized: "\(1) pts", bundle: enBundle, locale: en) == "1 pt")
        #expect(String(localized: "\(5) pts", bundle: enBundle, locale: en) == "5 pts")
        #expect(String(localized: "\(1) pts", bundle: frBundle, locale: fr) == "1 pt")
        #expect(String(localized: "\(5) pts", bundle: frBundle, locale: fr) == "5 pts")

        #expect(String(localized: "\(1) of \(1) achievements · \(1) of \(1) points", bundle: enBundle, locale: en)
                == "1 of 1 achievement · 1 of 1 point")
        #expect(String(localized: "\(1) of \(5) achievements · \(1) of \(10) points", bundle: frBundle, locale: fr)
                == "1 succès sur 5 · 1 point sur 10")
        #expect(String(localized: "\(2) of \(5) unlocked · \(25) of \(30) points", bundle: frBundle, locale: fr)
                == "2 débloqués sur 5 · 25 points sur 30")
        #expect(String(localized: "\(1) of \(5) unlocked · \(1) of \(30) points", bundle: frBundle, locale: fr)
                == "1 débloqué sur 5 · 1 point sur 30")
        #expect(AchievementsError.unknownGame.message(locale: fr) == "RetroAchievements ne connaît pas ce jeu.")
    }
}
