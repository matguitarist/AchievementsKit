import Foundation

/// One achievement of a game's set, as `r=patch` returns it.
public struct Achievement: Sendable, Equatable, Identifiable, Codable {
    public let id: Int
    public let title: String
    public let description: String
    public let points: Int
    /// The badge's file name on media.retroachievements.org, without ".png".
    public let badgeName: String
    /// 3 for the published set, 5 for achievements still being worked on.
    public let flags: Int

    public init(id: Int, title: String, description: String, points: Int, badgeName: String, flags: Int = Achievement.published) {
        self.id = id
        self.title = title
        self.description = description
        self.points = points
        self.badgeName = badgeName
        self.flags = flags
    }

    public static let published = 3
    public static let unofficial = 5

    public var isPublished: Bool { flags == Self.published }

    private static let badgeBaseURL = URL(string: "https://media.retroachievements.org/Badge")!

    /// The badge in colour, or greyed out while it's locked.
    public func badgeURL(locked: Bool = false) -> URL {
        let name = badgeName.isEmpty ? "00000" : badgeName
        return Self.badgeBaseURL.appending(component: "\(name)\(locked ? "_lock" : "").png")
    }
}

/// A game on retroachievements.org and its published achievements.
public struct AchievementSet: Sendable, Equatable, Codable {
    public let gameID: Int
    public let title: String
    public let iconURL: URL?
    public let achievements: [Achievement]

    public init(gameID: Int, title: String, iconURL: URL?, achievements: [Achievement]) {
        self.gameID = gameID
        self.title = title
        self.iconURL = iconURL
        self.achievements = achievements
    }

    /// The game's page on retroachievements.org, or nil for placeholder/sample sets with no ID.
    public var gameURL: URL? {
        guard gameID > 0 else { return nil }
        return URL(string: "https://retroachievements.org/game/\(gameID)")
    }
}

/// A set with what the player has unlocked: what a launcher shows next to Play.
public struct AchievementProgress: Sendable, Equatable, Codable {
    public let game: AchievementSet
    /// IDs of unlocked achievements, in the mode asked for (softcore unless hardcore was asked).
    public let unlocked: Set<Int>

    public init(game: AchievementSet, unlocked: Set<Int>) {
        self.game = game
        self.unlocked = unlocked
    }

    public var published: [Achievement] { game.achievements.filter(\.isPublished) }
    public var unlockedCount: Int { published.count { unlocked.contains($0.id) } }
    public var points: Int { published.reduce(0) { $0 + $1.points } }
    public var unlockedPoints: Int { published.filter { unlocked.contains($0.id) }.reduce(0) { $0 + $1.points } }
    public func isUnlocked(_ achievement: Achievement) -> Bool { unlocked.contains(achievement.id) }
}
