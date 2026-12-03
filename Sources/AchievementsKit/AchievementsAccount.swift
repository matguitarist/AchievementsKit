import Foundation

/// A RetroAchievements account as games and emulators are given it: the user name and the token
/// retroachievements.org handed out at sign-in (never the password), and whether to play in hardcore mode.
public struct AchievementsAccount: Sendable, Equatable, Codable {
    public let username: String
    public let token: String
    /// No save states, rewind, cheats or slow motion, for full points. Only clients RetroAchievements
    /// approved may offer it; others play softcore.
    public let hardcore: Bool

    public init(username: String, token: String, hardcore: Bool = false) {
        self.username = username
        self.token = token
        self.hardcore = hardcore
    }
}
