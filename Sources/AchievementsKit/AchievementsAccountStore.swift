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
    /// Why the last sign-in failed.
    public private(set) var error: AchievementsError?

    public init(storage: Storage, client: RetroAchievementsClient) {
        self.storage = storage
        self.client = client
        username = storage.account?.username
        hardcore = storage.defaults.bool(forKey: storage.hardcoreKey)
    }

    public var account: AchievementsAccount? { storage.account }

    public func signIn(username: String, password: String) async {
        isSigningIn = true
        error = nil
        defer { isSigningIn = false }
        do {
            let account = try await client.signIn(username: username, password: password)
            try storage.keychain.set(account.token, for: account.username)
            storage.defaults.set(account.username, forKey: storage.usernameKey)
            self.username = account.username
        } catch let failure as AchievementsError {
            error = failure
        } catch {
            self.error = .rejected(error.localizedDescription)
        }
    }

    public func signOut() {
        if let username { try? storage.keychain.remove(username) }
        storage.defaults.removeObject(forKey: storage.usernameKey)
        username = nil
        error = nil
    }
}
