import FileKit
import Foundation
import Testing
@testable import AchievementsKitUI

/// The launchers' achievements model, as Metroid Advance, Minish Cap, Oracle and Chrono Launcher Plus had it:
/// one progress per game (or region), read at most every ten minutes, failures kept per game.
@Suite @MainActor struct LibraryTests {
    enum Game: String, CaseIterable { case first, second }

    final class Clock { var now = Date(timeIntervalSince1970: 1_000_000) }

    static let answers = [
        "gameid": #"{"Success":true,"GameID":1234}"#,
        "patch": patchJSON,
        "unlocks": #"{"Success":true,"UserUnlocks":[1]}"#,
    ]

    func make(_ site: FakeSite, signedIn: Bool = true, fetches: Bool = true, clock: Clock = Clock())
        -> AchievementsLibrary<Game> {
        let storage = AchievementsAccountStore.Storage(keychain: .inMemory(service: "LibraryTests.\(UUID().uuidString)"),
                                                       defaultsSuite: "LibraryTests.\(UUID().uuidString)")
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        if signedIn { try? store.keep(AchievementsAccount(username: "Player", token: "tok")) }
        return AchievementsLibrary(store: store, fetches: fetches, now: { clock.now }) { "hash-\($0.rawValue)" }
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

    @Test func signedOutAsksNothingAndForgetsWhatItShowed() async {
        let site = FakeSite(Self.answers)
        let library = make(site)
        await library.refresh(.first)
        library.store.signOut()
        site.clear()
        await library.refresh(.first, force: true)
        #expect(site.sent.isEmpty && library.progress.isEmpty && library.failure.isEmpty)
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
        let missing = strings.filter { _, entry in
            let french = (entry["localizations"] as? [String: Any])?["fr"] as? [String: Any]
            return ((french?["stringUnit"] as? [String: Any])?["value"] as? String ?? "").isEmpty
        }
        #expect(missing.isEmpty, "No French for \(missing.keys.sorted())")
        for key in AchievementsWords.catalogKeys { #expect(strings[key] != nil, "Not in the catalog: \(key)") }
    }
}
