import FileKit
import Foundation
import Observation
import Testing
@testable import AchievementsKit
import AchievementsKitUI

/// Answers each request from a table keyed by its "r" field and records what was sent. No network.
final class FakeSite: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: String]
    private var requests: [URLRequest] = []
    var sent: [URLRequest] { lock.withLock { requests } }

    init(_ answers: [String: String]) { self.answers = answers }

    func answer(_ name: String, _ body: String) { lock.withLock { answers[name] = body } }
    func clear() { lock.withLock { requests = [] } }

    var transport: RetroAchievementsClient.Transport {
        { request in
            let answer = self.lock.withLock {
                self.requests.append(request)
                return self.answers[Self.fields(request)["r"] ?? ""]
            }
            return Data((answer ?? #"{"Success":false,"Error":"no answer"}"#).utf8)
        }
    }

    static func fields(_ request: URLRequest) -> [String: String] {
        var parts = URLComponents()
        parts.percentEncodedQuery = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }
}

let patchJSON = #"""
{"Success":true,"PatchData":{"ID":1234,"Title":"Sample Quest","ImageIconURL":"https://media.retroachievements.org/Images/000001.png",
"Achievements":[
 {"ID":1,"Title":"First Step","Description":"Start the game","Points":5,"BadgeName":"11111","Flags":3},
 {"ID":2,"Title":"Boss","Description":"Beat the boss","Points":25,"BadgeName":"22222","Flags":3},
 {"ID":3,"Title":"Draft","Description":"Not out yet","Points":10,"BadgeName":"33333","Flags":5}]}}
"""#

@Suite struct ClientTests {
    let account = AchievementsAccount(username: "Player", token: "tok")

    @Test func hashesTheWholeFileAsMD5() throws {
        #expect(ROMHash.md5(Data("abc".utf8)) == "900150983cd24fb0d6963f7d28e17f72")
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data((0..<3_000_000).map { UInt8($0 % 251) })
        try data.write(to: url)
        #expect(try ROMHash.md5(file: url) == ROMHash.md5(data))
    }

    @Test @MainActor func hashesAFileOffTheMainActorAndStopsWhenCancelled() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data((0..<3_000_000).map { UInt8($0 % 251) })
        try data.write(to: url)
        #expect(try await ROMHash.md5(contentsOf: url) == ROMHash.md5(data))
        let task = Task { try await ROMHash.md5(contentsOf: url) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func multiConsoleROMHashesMatchRcheevosRules() async throws {
        let payload = Data((0..<16_384).map { UInt8($0 % 251) })
        let expectedPayloadMD5 = ROMHash.md5(payload)

        // NES: 16-byte iNES header ("NES\x1a") and fwNES ("FDS\x1a") skipped; headerless hashed whole.
        var ines = Data([0x4E, 0x45, 0x53, 0x1A]) + Data(repeating: 0xAA, count: 12) + payload
        let fds = Data([0x46, 0x44, 0x53, 0x1A]) + Data(repeating: 0xBB, count: 12) + payload
        #expect(ROMHash.nes(ines) == expectedPayloadMD5)
        #expect(ROMHash.nes(fds) == expectedPayloadMD5)
        #expect(ROMHash.nes(payload) == expectedPayloadMD5)
        let nesURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: nesURL) }
        try ines.write(to: nesURL)
        #expect(try ROMHash.nes(file: nesURL) == expectedPayloadMD5)
        #expect(try await ROMHash.nes(contentsOf: nesURL) == expectedPayloadMD5)
        ines.removeAll()

        // SNES: 512-byte copier header skipped when size % 1024 == 512.
        let snesHeadered = Data(repeating: 0x55, count: 512) + payload
        #expect(ROMHash.snes(snesHeadered) == expectedPayloadMD5)
        #expect(ROMHash.snes(payload) == expectedPayloadMD5)
        let snesURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: snesURL) }
        try snesHeadered.write(to: snesURL)
        #expect(try ROMHash.snes(file: snesURL) == expectedPayloadMD5)
        #expect(try await ROMHash.snes(contentsOf: snesURL) == expectedPayloadMD5)

        // N64: .z64 (big-endian), .v64 (16-bit byte-swapped), .n64 (32-bit little-endian) produce identical hashes.
        let z64Body = Data((0..<1_100_000).map { UInt8($0 % 253) })
        let z64 = Data([0x80, 0x37, 0x12, 0x40]) + z64Body
        var v64Bytes = [UInt8](z64)
        for i in stride(from: 0, to: v64Bytes.count - 1, by: 2) { v64Bytes.swapAt(i, i + 1) }
        let v64 = Data(v64Bytes)
        var n64Bytes = [UInt8](z64)
        for i in stride(from: 0, to: n64Bytes.count - 3, by: 4) {
            n64Bytes.swapAt(i, i + 3)
            n64Bytes.swapAt(i + 1, i + 2)
        }
        let n64 = Data(n64Bytes)
        let expectedN64 = ROMHash.md5(z64)
        #expect(ROMHash.n64(z64) == expectedN64)
        #expect(ROMHash.n64(v64) == expectedN64)
        #expect(ROMHash.n64(n64) == expectedN64)

        let n64URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: n64URL) }
        try n64.write(to: n64URL)
        #expect(try ROMHash.n64(file: n64URL) == expectedN64)
        #expect(try await ROMHash.n64(contentsOf: n64URL) == expectedN64)
    }

    @Test func signInSendsLogin2AndKeepsOnlyTheToken() async throws {
        let site = FakeSite(["login2": #"{"Success":true,"User":"Player","Token":"abc123","Score":10}"#])
        let client = RetroAchievementsClient(userAgent: "Test/1.0", transport: site.transport)
        let account = try await client.signIn(username: "player", password: "p+ss word")
        #expect(account == AchievementsAccount(username: "Player", token: "abc123"))
        let request = try #require(site.sent.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Test/1.0")
        #expect(FakeSite.fields(request) == ["r": "login2", "u": "player", "p": "p+ss word"])
        #expect(String(decoding: request.httpBody!, as: UTF8.self).contains("p%2Bss"))
    }

    @Test func theSitesRefusalIsKept() async {
        let site = FakeSite(["login2": #"{"Success":false,"Error":"Invalid User/Password combination. Please try again"}"#])
        let client = RetroAchievementsClient(userAgent: "Test/1.0", transport: site.transport)
        await #expect(throws: AchievementsError.rejected("Invalid User/Password combination. Please try again")) {
            try await client.signIn(username: "a", password: "b")
        }
    }

    @Test func progressCountsOnlyThePublishedSet() async throws {
        let site = FakeSite([
            "gameid": #"{"Success":true,"GameID":1234}"#,
            "patch": patchJSON,
            "unlocks": #"{"Success":true,"UserUnlocks":[2,3],"GameID":1234,"HardcoreMode":false}"#,
        ])
        let client = RetroAchievementsClient(userAgent: "Test/1.0", transport: site.transport)
        let progress = try await client.progress(hash: "deadbeef", account: account)
        #expect(progress.game.title == "Sample Quest" && progress.game.achievements.count == 3)
        #expect(progress.published.map(\.id) == [1, 2])
        #expect(progress.unlockedCount == 1 && progress.points == 30 && progress.unlockedPoints == 25)
        let unlocks = try #require(site.sent.first { FakeSite.fields($0)["r"] == "unlocks" })
        #expect(FakeSite.fields(unlocks) == ["r": "unlocks", "u": "Player", "t": "tok", "g": "1234", "h": "0"])
        #expect(progress.game.achievements[0].badgeURL(locked: true).absoluteString == "https://media.retroachievements.org/Badge/11111_lock.png")
    }

    @Test func noConnectionIsANetworkFailureNotARefusal() async {
        let client = RetroAchievementsClient(userAgent: "T", httpTransport: { _ in throw URLError(.notConnectedToInternet) })
        await #expect(throws: AchievementsError.network(status: nil)) { try await client.signIn(username: "a", password: "b") }
    }

    @Test func anHTTPErrorIsANetworkFailureUnlessTheSiteSaysNo() async {
        func answering(_ status: Int, _ body: String) -> RetroAchievementsClient {
            RetroAchievementsClient(userAgent: "T", httpTransport: { request in
                (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            })
        }
        await #expect(throws: AchievementsError.network(status: 503)) {
            try await answering(503, "<html>Service Unavailable</html>").signIn(username: "a", password: "b")
        }
        await #expect(throws: AchievementsError.network(status: 500)) {
            try await answering(500, #"{"Success":true,"User":"a","Token":"t"}"#).signIn(username: "a", password: "b")
        }
        // rcheevos reads the JSON of a 401 or 403: the site's refusal, with its words.
        await #expect(throws: AchievementsError.rejected("Invalid User/Password combination. Please try again")) {
            try await answering(401, #"{"Success":false,"Status":401,"Code":"invalid_credentials","Error":"Invalid User/Password combination. Please try again"}"#)
                .signIn(username: "a", password: "b")
        }
        let account = try? await answering(200, #"{"Success":true,"User":"a","Token":"t"}"#).signIn(username: "a", password: "b")
        #expect(account?.token == "t")
    }

    @Test func anUnknownROMSaysSo() async {
        let site = FakeSite(["gameid": #"{"Success":true,"GameID":0}"#])
        let client = RetroAchievementsClient(userAgent: "Test/1.0", transport: site.transport)
        await #expect(throws: AchievementsError.unknownGame) { try await client.gameID(hash: "00") }
    }

    @Test func invalidOrEmptyHashesDoNotHitTheNetwork() async {
        let site = FakeSite(["gameid": #"{"Success":true,"GameID":1234}"#])
        let client = RetroAchievementsClient(userAgent: "Test/1.0", transport: site.transport)
        for badHash in ["", "   ", "bad hash", "dead\nbeef", "../secret"] {
            await #expect(throws: AchievementsError.unknownGame) { try await client.gameID(hash: badHash) }
        }
        #expect(site.sent.isEmpty)
    }

    @Test func responsesRequireSuccessTrue() async {
        for body in ["{}", #"{"Maintenance":true}"#, #"{"Success":null}"#, #"{"Success":"true"}"#] {
            let client = RetroAchievementsClient(userAgent: "T", transport: { _ in Data(body.utf8) })
            await #expect(throws: AchievementsError.unreadable) { try await client.verify(account) }
            await #expect(throws: AchievementsError.unreadable) { try await client.unlocks(gameID: 1, account: account) }
            await #expect(throws: AchievementsError.unreadable) { try await client.gameID(hash: "deadbeef") }
            await #expect(throws: AchievementsError.unreadable) { try await client.signIn(username: "u", password: "p") }
            await #expect(throws: AchievementsError.unreadable) { try await client.achievementSet(gameID: 1, account: account) }
        }
    }

    @Test func retries429And5xxWithRetryAfterAndStopsOnRefusal() async throws {
        final class State: @unchecked Sendable {
            private let lock = NSLock()
            var attempts = 0
            var sleeps: [TimeInterval] = []
        }

        // 429 with Retry-After: 2, then 503 with no header, then 200.
        let state = State()
        let client = RetroAchievementsClient(
            userAgent: "T",
            maxRetries: 2,
            sleep: { delay in state.sleeps.append(delay) },
            httpTransport: { request in
                let attempt = state.attempts
                state.attempts += 1
                if attempt == 0 {
                    let response = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "2"])!
                    return (Data("rate limited".utf8), response)
                } else if attempt == 1 {
                    let response = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!
                    return (Data("unavailable".utf8), response)
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"Success":true,"GameID":42}"#.utf8), response)
            }
        )
        let id = try await client.gameID(hash: "deadbeef")
        #expect(id == 42)
        #expect(state.attempts == 3)
        #expect(state.sleeps == [2.0, 0.5])

        // Refusal in body on 503 is never retried.
        let refusalState = State()
        let refusing = RetroAchievementsClient(
            userAgent: "T",
            maxRetries: 2,
            sleep: { delay in refusalState.sleeps.append(delay) },
            httpTransport: { request in
                refusalState.attempts += 1
                let response = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"Success":false,"Error":"Account suspended"}"#.utf8), response)
            }
        )
        await #expect(throws: AchievementsError.rejected("Account suspended")) {
            try await refusing.verify(account)
        }
        #expect(refusalState.attempts == 1 && refusalState.sleeps.isEmpty)
    }

    @Test func badgeURLSafelyEncodesAndGameURLGuardsID() {
        let weird = Achievement(id: 1, title: "T", description: "D", points: 5, badgeName: "my badge#1")
        #expect(weird.badgeURL().absoluteString == "https://media.retroachievements.org/Badge/my%20badge%231.png")
        let empty = Achievement(id: 2, title: "T", description: "D", points: 5, badgeName: "")
        #expect(empty.badgeURL(locked: true).absoluteString == "https://media.retroachievements.org/Badge/00000_lock.png")
        #expect(AchievementSet(gameID: 0, title: "Sample", iconURL: nil, achievements: []).gameURL == nil)
        #expect(AchievementSet(gameID: 1234, title: "Game", iconURL: nil, achievements: []).gameURL?.absoluteString == "https://retroachievements.org/game/1234")
    }

    @Test func theUserAgentNamesAppSystemAndKit() {
        let agent = RetroAchievementsClient.userAgent(app: "Sample", version: "1.2.3")
        #expect(agent.hasPrefix("Sample/1.2.3 (macOS ") && agent.hasSuffix(" AchievementsKit/\(RetroAchievementsClient.kitVersion)"))
    }
}

@Suite @MainActor struct StoreTests {
    func storage() -> AchievementsAccountStore.Storage {
        .init(keychain: .inMemory(service: "AchievementsKitTests.\(UUID().uuidString)"), defaultsSuite: "AchievementsKitTests.\(UUID().uuidString)")
    }

    @Test func signInKeepsTheTokenInTheKeychainAndSignOutForgetsIt() async {
        let site = FakeSite(["login2": #"{"Success":true,"User":"Player","Token":"abc123"}"#])
        let storage = storage()
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        #expect(store.account == nil)
        await store.signIn(username: "player", password: "secret")
        #expect(store.username == "Player" && store.error == nil)
        #expect(storage.account == AchievementsAccount(username: "Player", token: "abc123"))
        #expect(storage.keychain.string(for: "Player") == "abc123")
        // A second store over the same storage finds the account, as a new launch would.
        #expect(AchievementsAccountStore(storage: storage, client: store.client).username == "Player")
        store.signOut()
        #expect(store.account == nil && storage.keychain.string(for: "Player") == nil)
    }

    @Test func keepUpdatesAndPersistsHardcoreAndCachesTokenInMemory() throws {
        let storage = storage()
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: FakeSite([:]).transport))
        try store.keep(AchievementsAccount(username: "Player", token: "tok", hardcore: true))
        #expect(store.hardcore == true)
        #expect(storage.defaults.bool(forKey: storage.hardcoreKey) == true)
        #expect(store.account == AchievementsAccount(username: "Player", token: "tok", hardcore: true))

        // Cached in memory: removing directly from keychain doesn't hit IPC on reads of `store.account`.
        try storage.keychain.remove("Player")
        #expect(store.account == AchievementsAccount(username: "Player", token: "tok", hardcore: true))

        // A newly created store over the same defaults reads hardcore: true.
        try storage.keychain.set("tok", for: "Player")
        let relaunched = AchievementsAccountStore(storage: storage, client: store.client)
        #expect(relaunched.hardcore == true && relaunched.account?.hardcore == true)
    }

    @Test func clearErrorResetsStaleSignInError() async {
        let site = FakeSite([:])
        let store = AchievementsAccountStore(storage: storage(), client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        await store.signIn(username: "a", password: "b")
        #expect(store.error != nil)
        store.clearError()
        #expect(store.error == nil)
    }

    @Test func aRefusedSignInKeepsNothing() async {
        let site = FakeSite([:])
        let storage = storage()
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        await store.signIn(username: "a", password: "b")
        #expect(store.error == .rejected("no answer") && store.username == nil && storage.account == nil)
    }

    /// Flips when Observation reports a change, as a SwiftUI view would redraw.
    final class Changed: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var value: Bool { lock.withLock { flag } }
        func set() { lock.withLock { flag = true } }
    }

    func watchAccount(of store: AchievementsAccountStore) -> Changed {
        let changed = Changed()
        withObservationTracking { _ = store.account } onChange: { changed.set() }
        return changed
    }

    @Test func viewsShowingTheAccountRedrawWhenItChanges() async {
        let site = FakeSite(["login2": #"{"Success":true,"User":"Player","Token":"abc123"}"#])
        let store = AchievementsAccountStore(storage: storage(), client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        let signedIn = watchAccount(of: store)
        await store.signIn(username: "player", password: "secret")
        #expect(signedIn.value && store.account?.username == "Player")
        let hardcore = watchAccount(of: store)
        store.hardcore = true
        #expect(hardcore.value && store.account?.hardcore == true)
        let signedOut = watchAccount(of: store)
        store.signOut()
        #expect(signedOut.value && store.account == nil)
    }

    @Test func signingInOfflineSaysTheSiteCantBeReached() async {
        let store = AchievementsAccountStore(storage: storage(),
                                             client: RetroAchievementsClient(userAgent: "T", httpTransport: { _ in throw URLError(.timedOut) }))
        await store.signIn(username: "a", password: "b")
        #expect(store.error == .network(status: nil) && store.account == nil)
    }

    @Test func pressingSignInTwiceSendsOneSignIn() async {
        let site = FakeSite(["login2": #"{"Success":true,"User":"Player","Token":"abc123"}"#])
        let slow: RetroAchievementsClient.Transport = { request in
            try await Task.sleep(for: .milliseconds(50))
            return try await site.transport(request)
        }
        let store = AchievementsAccountStore(storage: storage(), client: RetroAchievementsClient(userAgent: "T", transport: slow))
        async let first: Void = store.signIn(username: "player", password: "secret")
        async let second: Void = store.signIn(username: "player", password: "secret")
        _ = await (first, second)
        #expect(site.sent.count == 1 && store.username == "Player")
    }

    @Test func signingInAsSomeoneElseForgetsTheFirstToken() async {
        let site = FakeSite(["login2": #"{"Success":true,"User":"First","Token":"one"}"#])
        let storage = storage()
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: site.transport))
        await store.signIn(username: "first", password: "a")
        let other = FakeSite(["login2": #"{"Success":true,"User":"Second","Token":"two"}"#])
        let switched = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: other.transport))
        await switched.signIn(username: "second", password: "b")
        #expect(switched.account == AchievementsAccount(username: "Second", token: "two"))
        #expect(storage.keychain.string(for: "First") == nil)
    }

    @Test func aRevokedTokenSignsOutAtLaunchButAnOfflineLaunchKeepsTheAccount() async {
        let storage = storage()
        try? storage.keychain.set("old", for: "Player")
        storage.defaults.set("Player", forKey: storage.usernameKey)
        let fine = FakeSite(["login2": #"{"Success":true,"User":"Player","Token":"old"}"#])
        let store = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: fine.transport))
        #expect(await store.checkSignIn() == nil && store.account != nil)
        #expect(FakeSite.fields(fine.sent[0]) == ["r": "login2", "u": "Player", "t": "old"])

        let offline = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", httpTransport: { _ in throw URLError(.notConnectedToInternet) }))
        #expect(await offline.checkSignIn() == .network(status: nil))
        #expect(offline.account != nil && offline.error == nil)

        let revoked = FakeSite(["login2": #"{"Success":false,"Error":"Invalid user/token combination."}"#])
        let refused = AchievementsAccountStore(storage: storage, client: RetroAchievementsClient(userAgent: "T", transport: revoked.transport))
        #expect(await refused.checkSignIn() == .rejected("Invalid user/token combination."))
        #expect(refused.account == nil && refused.error == .rejected("Invalid user/token combination."))
        #expect(storage.account == nil)
    }

    @Test func errorsHaveWords() {
        #expect(AchievementsSignInSection<AchievementsPasswordNote>.message(for: .rejected("Site words")) == "Site words")
        #expect(!AchievementsSignInSection<AchievementsPasswordNote>.message(for: .unreadable).isEmpty)
        #expect(AchievementsSignInSection<AchievementsPasswordNote>.message(for: .network(status: nil))
                != AchievementsSignInSection<AchievementsPasswordNote>.message(for: .rejected("")))
        #expect(!AchievementsSignInSection<AchievementsPasswordNote>.message(for: .keychain).isEmpty)
    }
}
