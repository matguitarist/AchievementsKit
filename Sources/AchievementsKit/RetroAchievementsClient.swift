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
    private let maxRetries: Int
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    /// `userAgent` is "App/1.2.3 (macOS 26.2) AchievementsKit/0.1"; see `userAgent(app:version:)`. With no `transport`,
    /// requests go through `URLSession.shared` and the HTTP status is checked.
    public init(userAgent: String, transport: Transport? = nil) {
        self.userAgent = userAgent
        self.maxRetries = 2
        self.sleep = { try await Task.sleep(for: .seconds($0)) }
        if let transport {
            self.transport = { request in (try await transport(request), URLResponse()) }
        } else {
            self.transport = { request in try await URLSession.shared.data(for: request) }
        }
    }

    /// A transport that also returns the response, so its HTTP status is checked (tests, a custom URLSession).
    public init(userAgent: String, httpTransport: @escaping HTTPTransport) {
        self.init(userAgent: userAgent, maxRetries: 2, httpTransport: httpTransport)
    }

    package init(
        userAgent: String,
        maxRetries: Int = 2,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        httpTransport: @escaping HTTPTransport
    ) {
        self.userAgent = userAgent
        self.maxRetries = max(0, maxRetries)
        self.sleep = sleep
        self.transport = httpTransport
    }

    /// "App/1.2.3 (macOS 26.2) AchievementsKit/0.1" (or iOS): the app, its version and the system, then this kit.
    public static func userAgent(app: String, version: String) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let system = "iOS"
        #else
        let system = "macOS"
        #endif
        return "\(app)/\(version) (\(system) \(os.majorVersion).\(os.minorVersion)) AchievementsKit/\(kitVersion)"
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

    /// The game a ROM hash belongs to (`gameid`); `AchievementsError.unknownGame` when none or when `hash` is empty/invalid.
    public func gameID(hash: String) async throws -> Int {
        guard Self.isValidHash(hash) else { throw AchievementsError.unknownGame }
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

    private struct Envelope<Payload: Decodable>: Decodable {
        let Success: Bool?
        let Error: String?
        let payload: Payload?

        private enum CodingKeys: String, CodingKey {
            case Success, Error
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            Success = try container.decodeIfPresent(Bool.self, forKey: .Success)
            Error = try container.decodeIfPresent(String.self, forKey: .Error)
            if Success == true {
                payload = try Payload(from: decoder)
            } else {
                payload = nil
            }
        }
    }

    private static func isValidHash(_ hash: String) -> Bool {
        guard !hash.isEmpty else { return false }
        return hash.unicodeScalars.allSatisfy {
            ($0.value >= 0x30 && $0.value <= 0x39) ||
            ($0.value >= 0x41 && $0.value <= 0x5A) ||
            ($0.value >= 0x61 && $0.value <= 0x7A) ||
            $0.value == 0x2D ||
            $0.value == 0x5F
        }
    }

    private static func retryDelay(for response: HTTPURLResponse, attempt: Int) -> TimeInterval {
        if let raw = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            if let seconds = TimeInterval(raw), seconds.isFinite {
                return min(max(0, seconds), 30)
            }
            if let date = parseHTTPDate(raw) {
                return min(max(0, date.timeIntervalSinceNow), 30)
            }
        }
        return 0.25 * pow(2.0, Double(attempt))
    }

    private static func parseHTTPDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    /// Throws only `AchievementsError`, or `CancellationError` when the task was cancelled.
    private func send<Response: Decodable>(_ fields: [String: String]) async throws -> Response {
        for attempt in 0...maxRetries {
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

            let envelope = try? JSONDecoder().decode(Envelope<Response>.self, from: data)
            // As rcheevos does, a refusal in the body counts whatever the HTTP status (the site answers 401 or 403 with one).
            if envelope?.Success == false {
                throw AchievementsError.rejected(envelope?.Error ?? "")
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                if (http.statusCode == 429 || (500...599).contains(http.statusCode)), attempt < maxRetries {
                    try Task.checkCancellation()
                    try await sleep(Self.retryDelay(for: http, attempt: attempt))
                    continue
                }
                throw AchievementsError.network(status: http.statusCode)
            }
            guard let envelope, envelope.Success == true, let payload = envelope.payload else {
                throw AchievementsError.unreadable
            }
            return payload
        }
        throw AchievementsError.unreadable
    }
}
