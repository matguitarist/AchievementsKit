import FileKit
import Foundation
import Observation

/// The signed-in account: the user name and hardcore choice in the app's defaults, the token in the
/// Keychain. Signing in sends the password to retroachievements.org once; it is never kept.
@Observable
@MainActor
public final class AchievementsAccountStore {
    /// Where an app keeps the account. The defaults' keys and the Keychain service are the app's own, so an
    /// app that had its own sign-in keeps its people signed in.
    public struct Storage: Sendable {
        public var keychain: Keychain
        public var usernameKey: String
        public var hardcoreKey: String
        public var defaultsSuite: String?

        public init(keychainService: String, usernameKey: String = "retroAchievementsUser",
                    hardcoreKey: String = "retroAchievementsHardcore", defaultsSuite: String? = nil) {
            self.init(keychain: Keychain(service: keychainService), usernameKey: usernameKey, hardcoreKey: hardcoreKey,
                      defaultsSuite: defaultsSuite)
        }

        public init(keychain: Keychain, usernameKey: String = "retroAchievementsUser",
                    hardcoreKey: String = "retroAchievementsHardcore", defaultsSuite: String? = nil) {
            self.keychain = keychain
            self.usernameKey = usernameKey
            self.hardcoreKey = hardcoreKey
            self.defaultsSuite = defaultsSuite
        }

        var defaults: UserDefaults { defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

        /// The account, read where any thread can: nil until signed in.
        public var account: AchievementsAccount? {
            guard let username = defaults.string(forKey: usernameKey),
                  let token = keychain.string(for: username) else { return nil }
            return AchievementsAccount(username: username, token: token, hardcore: defaults.bool(forKey: hardcoreKey))
        }
    }

    public let storage: Storage
    public let client: RetroAchievementsClient

    public private(set) var username: String?
    /// Only for apps whose games RetroAchievements approved for hardcore; the rest leave it off.
    public var hardcore: Bool {
        didSet { storage.defaults.set(hardcore, forKey: storage.hardcoreKey) }
    }
    public private(set) var isSigningIn = false
    /// Cached token from the Keychain, kept in memory so `account` never runs synchronous Keychain IPC on `@MainActor`.
    private var token: String?
    /// Why the last sign-in failed.
    public private(set) var error: AchievementsError?

    private struct SignOutObserver {
        weak var owner: AnyObject?
        let handler: @MainActor () -> Void
    }
    @ObservationIgnored private var signOutObservers: [SignOutObserver] = []

    public init(storage: Storage, client: RetroAchievementsClient) {
        self.storage = storage
        self.client = client
        let kept = storage.account
        username = kept?.username
        token = kept?.token
        hardcore = storage.defaults.bool(forKey: storage.hardcoreKey)
    }

    /// The signed-in account, built from the observed user name, cached token and hardcore choice, so a
    /// view reading it redraws on sign-in, sign-out and a hardcore change without hitting Keychain IPC.
    public var account: AchievementsAccount? {
        guard let username, let token else { return nil }
        return AchievementsAccount(username: username, token: token, hardcore: hardcore)
    }

    /// Signs in and keeps the token; a sign-in already under way makes this return at once. Signing in as
    /// someone else removes the previous account's token.
    public func signIn(username: String, password: String) async {
        guard !isSigningIn else { return }
        isSigningIn = true
        error = nil
        defer { isSigningIn = false }
        do {
            try keep(try await client.signIn(username: username, password: password))
        } catch let failure as AchievementsError {
            error = failure
        } catch {
            // Cancelled: the client and keep(_:) throw only AchievementsError otherwise.
        }
    }

    /// Keeps an account whose token came from elsewhere (an older sign-in of the app's own, a snapshot's sample
    /// account) as if it had just signed in, replacing any other. Throws `AchievementsError.keychain`.
    public func keep(_ account: AchievementsAccount) throws {
        let previous = self.username ?? storage.defaults.string(forKey: storage.usernameKey)
        do { try storage.keychain.set(account.token, for: account.username) } catch { throw AchievementsError.keychain }
        if let previous, previous != account.username { try? storage.keychain.remove(previous) }
        storage.defaults.set(account.username, forKey: storage.usernameKey)
        username = account.username
        token = account.token
        hardcore = account.hardcore
        error = nil
    }

    /// Clears the last sign-in error, e.g. when the person edits their credentials.
    public func clearError() {
        error = nil
    }

    /// Asks retroachievements.org whether the kept token still works, as an app does at launch. A token the
    /// site refuses (a changed password, a revoked token) signs out, with `error` saying why; a network failure
    /// keeps the account. Returns what went wrong, nil when the token is good or nobody is signed in.
    @discardableResult
    public func checkSignIn() async -> AchievementsError? {
        guard let account, !isSigningIn else { return nil }
        do {
            try await client.verify(account)
            return nil
        } catch let failure as AchievementsError {
            // Only drop the account still signed in: someone may have signed out or in meanwhile.
            if case .rejected = failure, self.account?.username == account.username, self.account?.token == account.token {
                signOut()
                error = failure
            }
            return failure
        } catch {
            return nil
        }
    }

    public func signOut() {
        if let username { try? storage.keychain.remove(username) }
        storage.defaults.removeObject(forKey: storage.usernameKey)
        username = nil
        token = nil
        error = nil
        signOutObservers.removeAll { $0.owner == nil }
        for observer in signOutObservers {
            observer.handler()
        }
    }

    package func addSignOutObserver(_ owner: AnyObject, handler: @escaping @MainActor () -> Void) {
        signOutObservers.removeAll { $0.owner == nil }
        signOutObservers.append(SignOutObserver(owner: owner, handler: handler))
    }
}
