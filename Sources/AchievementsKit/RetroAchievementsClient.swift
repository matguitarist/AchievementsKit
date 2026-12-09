import Foundation

/// What went wrong talking to retroachievements.org. Apps word these in their own languages; `rejected`
/// carries the site's own message (in English) for the log.
public enum AchievementsError: Error, Equatable, Sendable {
    /// The site said no: a wrong password, an expired token, an unknown user.
    case rejected(String)
    /// The site answered something this kit can't read.
    case unreadable
    /// The ROM isn't one retroachievements.org knows.
    case unknownGame
    /// retroachievements.org couldn't be reached (no connection, a timeout: `status` is nil) or answered with an
    /// HTTP error and no refusal of its own (`status` is the code). Worth trying again later.
    case network(status: Int?)
    /// The token couldn't be kept in the Keychain.
    case keychain
}

/// The requests RetroArch, the emulators and rcheevos send to `dorequest.php`, form-encoded. Every
/// call names the app in its User-Agent, as RetroAchievements asks of clients.
public struct RetroAchievementsClient: Sendable {
    /// Sends a request and returns only the body; every answer counts as HTTP 200.
    public typealias Transport = @Sendable (URLRequest) async throws -> Data
    /// Sends a request and returns the body and the response, whose HTTP status is checked.
    public typealias HTTPTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public let userAgent: String
    public var endpoint = URL(string: "https://retroachievements.org/dorequest.php")!
    private let transport: HTTPTransport

    /// `userAgent` is "App/1.2.3 (macOS 26.2)"; see `userAgent(app:version:)`. With no `transport`, requests go
    /// through `URLSession.shared` and the HTTP status is checked.
    public init(userAgent: String, transport: Transport? = nil) {
        self.userAgent = userAgent
        if let transport {
            self.transport = { request in (try await transport(request), URLResponse()) }
        } else {
            self.transport = { request in try await URLSession.shared.data(for: request) }
        }
    }

    /// A transport that also returns the response, so its HTTP status is checked (tests, a custom URLSession).
    public init(userAgent: String, httpTransport: @escaping HTTPTransport) {
        self.userAgent = userAgent
        self.transport = httpTransport
    }

    /// "App/1.2.3 (macOS 26.2) AchievementsKit/0.1": the app, its version and the system, then this kit.
    public static func userAgent(app: String, version: String) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(app)/\(version) (macOS \(os.majorVersion).\(os.minorVersion)) AchievementsKit/\(kitVersion)"
    }

    public static let kitVersion = "0.1"

    // MARK: Requests

    /// Signs in with a password (`login2`). Only the returned token should be kept.
    public func signIn(username: String, password: String) async throws -> AchievementsAccount {
        struct Response: Decodable { let User: String?; let Token: String? }
        let response: Response = try await send(["r": "login2", "u": username, "p": password])
        guard let user = response.User, let token = response.Token else { throw AchievementsError.unreadable }
        return AchievementsAccount(username: user, token: token)
    }

    /// Checks a kept token still works (`login2` with the token).
    public func verify(_ account: AchievementsAccount) async throws {
        struct Response: Decodable { let User: String? }
        let _: Response = try await send(["r": "login2", "u": account.username, "t": account.token])
    }

    /// The game a ROM hash belongs to (`gameid`); `AchievementsError.unknownGame` when none.
    public func gameID(hash: String) async throws -> Int {
        struct Response: Decodable { let GameID: Int? }
        let response: Response = try await send(["r": "gameid", "m": hash])
        guard let id = response.GameID, id > 0 else { throw AchievementsError.unknownGame }
        return id
    }

    /// A game's achievements (`patch`).
    public func achievementSet(gameID: Int, account: AchievementsAccount) async throws -> AchievementSet {
        struct Item: Decodable {
            let ID: Int; let Title: String; let Description: String?; let Points: Int; let BadgeName: String?; let Flags: Int?
        }
        struct Patch: Decodable { let ID: Int; let Title: String; let ImageIconURL: String?; let Achievements: [Item]? }
        struct Response: Decodable { let PatchData: Patch? }
        let response: Response = try await send(["r": "patch", "u": account.username, "t": account.token, "g": String(gameID)])
        guard let patch = response.PatchData else { throw AchievementsError.unreadable }
        let achievements = (patch.Achievements ?? []).map {
            Achievement(id: $0.ID, title: $0.Title, description: $0.Description ?? "", points: $0.Points,
                        badgeName: $0.BadgeName ?? "00000", flags: $0.Flags ?? Achievement.published)
        }
        return AchievementSet(gameID: patch.ID, title: patch.Title, iconURL: patch.ImageIconURL.flatMap(URL.init(string:)),
                              achievements: achievements)
    }

    /// The achievements of a game the player has unlocked (`unlocks`), softcore unless `hardcore`.
    public func unlocks(gameID: Int, account: AchievementsAccount, hardcore: Bool = false) async throws -> Set<Int> {
        struct Response: Decodable { let UserUnlocks: [Int]? }
        let response: Response = try await send(["r": "unlocks", "u": account.username, "t": account.token,
                                                 "g": String(gameID), "h": hardcore ? "1" : "0"])
        return Set(response.UserUnlocks ?? [])
    }

    /// Everything a launcher shows for a ROM: its set and the player's unlocks.
    public func progress(hash: String, account: AchievementsAccount, hardcore: Bool = false) async throws -> AchievementProgress {
        let id = try await gameID(hash: hash)
        async let game = achievementSet(gameID: id, account: account)
        async let unlocked = unlocks(gameID: id, account: account, hardcore: hardcore)
        return try await AchievementProgress(game: game, unlocked: unlocked)
    }

    // MARK: Transport

    /// The form body, with "+" encoded so the site doesn't read it as a space.
    public static func formBody(_ fields: [String: String]) -> Data {
        var form = URLComponents()
        form.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
    }

    func request(_ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = Self.formBody(fields)
        return request
    }

    private struct Status: Decodable { let Success: Bool?; let Error: String? }

    /// Throws only `AchievementsError`, or `CancellationError` when the task was cancelled.
    private func send<Response: Decodable>(_ fields: [String: String]) async throws -> Response {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request(fields))
        } catch let error as AchievementsError {
            throw error
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw AchievementsError.network(status: nil)
        }
        let status = try? JSONDecoder().decode(Status.self, from: data)
        // As rcheevos does, a refusal in the body counts whatever the HTTP status (the site answers 401 or 403 with one).
        if status?.Success == false { throw AchievementsError.rejected(status?.Error ?? "") }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AchievementsError.network(status: http.statusCode)
        }
        guard status != nil else { throw AchievementsError.unreadable }
        do { return try JSONDecoder().decode(Response.self, from: data) } catch { throw AchievementsError.unreadable }
    }
}
