import SwiftUI

/// The words around a game's achievements. The kit says the rest in English and French; the app gives the
/// game's name and, if it likes, its own title, help and note (already in the person's language).
public struct AchievementsWords {
    /// "Metroid Fusion": in the sheet's title and the row's help.
    public var gameName: String
    /// Under the list, e.g. how unlocks are earned in this app; nil for none.
    public var note: String?
    /// Replaces "<game> Achievements".
    public var title: String?
    /// Replaces "Show <game>'s achievements on RetroAchievements".
    public var help: String?

    public init(gameName: String, note: String? = nil, title: String? = nil, help: String? = nil) {
        self.gameName = gameName
        self.note = note
        self.title = title
        self.help = help
    }

    var sheetTitle: String { title ?? String(localized: "\(gameName) Achievements", bundle: .module) }
    var rowHelp: String { help ?? String(localized: "Show \(gameName)'s achievements on RetroAchievements", bundle: .module) }

    static func summary(_ progress: AchievementProgress) -> String {
        String(localized: "\(progress.unlockedCount) of \(progress.published.count) achievements · \(progress.unlockedPoints) of \(progress.points) points",
               bundle: .module)
    }

    static func unlockedSummary(_ progress: AchievementProgress) -> String {
        String(localized: "\(progress.unlockedCount) of \(progress.published.count) unlocked · \(progress.unlockedPoints) of \(progress.points) points",
               bundle: .module)
    }

    static func points(_ points: Int) -> String { String(localized: "\(points) pts", bundle: .module) }
    static var loading: String { String(localized: "Loading achievements…", bundle: .module) }
    static var unavailable: String { String(localized: "Achievements unavailable", bundle: .module) }
    static var done: String { String(localized: "Done", bundle: .module) }
    static var unlocked: String { String(localized: "Unlocked", bundle: .module) }
    static var locked: String { String(localized: "Locked", bundle: .module) }

    /// Every catalog key these views use, for the test that each has its French.
    static let catalogKeys = [
        "%@ Achievements", "Show %@'s achievements on RetroAchievements",
        "%lld of %lld achievements · %lld of %lld points", "%lld of %lld unlocked · %lld of %lld points", "%lld pts",
        "Loading achievements…", "Achievements unavailable", "Done", "Unlocked", "Locked",
    ]
}

/// The app's art and measures. The defaults are the Launcher Plus apps' (their Space and Radius tokens).
public struct AchievementsAppearance {
    public struct Spacing {
        public var xs: CGFloat = 4, sm: CGFloat = 8, md: CGFloat = 12, lg: CGFloat = 16
        public init() {}
    }

    /// The row's symbol, and the one shown when achievements can't be read.
    public var symbol = "trophy.fill"
    public var unavailableSymbol = "trophy"
    /// Drawn on the placeholder badge.
    public var unlockedSymbol = "trophy.fill"
    public var lockedSymbol = "lock.fill"
    public var badgeSize: CGFloat = 44
    public var badgeCornerRadius: CGFloat = 8
    public var lockedOpacity = 0.7
    public var spacing = Spacing()
    public var sheetSize = CGSize(width: 520, height: 560)
    /// False in test runs: badges are never fetched from media.retroachievements.org.
    public var loadsBadges = true
    /// The app's own art where no badge is drawn (loading, a test run), instead of the symbol on grey.
    public var placeholder: ((Achievement, _ unlocked: Bool) -> AnyView)?

    public init() {}
    public static var standard: AchievementsAppearance { AchievementsAppearance() }
}

public extension AchievementsError {
    /// The error in the person's language; the site's own words when it gave a reason.
    var message: String {
        switch self {
        case .rejected(let reason) where !reason.isEmpty: reason
        case .rejected: String(localized: "RetroAchievements didn't accept that sign-in.", bundle: .module)
        case .unreadable: String(localized: "RetroAchievements didn't answer as expected. Try again later.", bundle: .module)
        case .unknownGame: String(localized: "RetroAchievements doesn't know this game.", bundle: .module)
        case .network(status: nil): String(localized: "Can't reach RetroAchievements. Check your connection and try again.", bundle: .module)
        case .network: String(localized: "RetroAchievements isn't answering right now. Try again later.", bundle: .module)
        case .keychain: String(localized: "The sign-in couldn't be kept in the Keychain.", bundle: .module)
        }
    }
}

/// Under Play: "2 of 5 achievements · 15 of 100 points", opening the list (it sets `library.shown`). Loading,
/// then "Achievements unavailable" with the reason in its help. Nothing while signed out. Reads the game
/// when it appears and when the account changes.
public struct AchievementsSummaryRow<Key: Hashable>: View {
    private let library: AchievementsLibrary<Key>
    private let key: Key
    private let words: AchievementsWords
    private let appearance: AchievementsAppearance

    public init(library: AchievementsLibrary<Key>, key: Key, words: AchievementsWords, appearance: AchievementsAppearance = .standard) {
        self.library = library
        self.key = key
        self.words = words
        self.appearance = appearance
    }

    private struct RefreshID: Equatable {
        let key: Key
        let username: String?
        let hardcore: Bool
    }

    public var body: some View {
        Group {
            if let progress = library.progress[key] {
                Button {
                    library.shown = key
                } label: {
                    Label(AchievementsWords.summary(progress), systemImage: appearance.symbol)
                }
                .buttonStyle(.borderless)
                .help(words.rowHelp)
            } else if library.loading.contains(key) {
                HStack(spacing: appearance.spacing.sm) {
                    ProgressView().controlSize(.small)
                    Text(AchievementsWords.loading).foregroundStyle(.secondary)
                }
            } else if let failure = library.failure[key] {
                Label(AchievementsWords.unavailable, systemImage: appearance.unavailableSymbol)
                    .foregroundStyle(.secondary)
                    .help(failure.message)
            }
        }
        .font(.callout)
        .task(id: RefreshID(key: key, username: library.store.username, hardcore: library.store.hardcore)) {
            await library.refresh(key)
        }
    }
}

/// A game's achievements, unlocked first, with their badges, and a Done button.
public struct AchievementsSheet<Key: Hashable>: View {
    @Environment(\.dismiss) private var dismiss
    private let library: AchievementsLibrary<Key>
    private let key: Key
    private let words: AchievementsWords
    private let appearance: AchievementsAppearance

    public init(library: AchievementsLibrary<Key>, key: Key, words: AchievementsWords, appearance: AchievementsAppearance = .standard) {
        self.library = library
        self.key = key
        self.words = words
        self.appearance = appearance
    }

    public var body: some View {
        let space = appearance.spacing
        VStack(alignment: .leading, spacing: 0) {
            if let progress = library.progress[key] {
                VStack(alignment: .leading, spacing: space.xs) {
                    Text(words.sheetTitle).font(.title2.bold())
                    Text(AchievementsWords.unlockedSummary(progress)).foregroundStyle(.secondary)
                }
                .padding(space.lg)
                Divider()
                AchievementsList(progress: progress, appearance: appearance)
            }
            Divider()
            HStack {
                if let note = words.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: space.lg)
                Button(AchievementsWords.done) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(space.lg)
        }
        .frame(width: appearance.sheetSize.width, height: appearance.sheetSize.height)
    }
}

public extension View {
    /// Presents `AchievementsSheet` for `library.shown`, as the summary row asks.
    func achievementsSheet<Key: Hashable>(_ library: AchievementsLibrary<Key>, appearance: AchievementsAppearance = .standard,
                                          words: @escaping (Key) -> AchievementsWords) -> some View {
        sheet(isPresented: Binding(get: { library.shown != nil }, set: { if !$0 { library.shown = nil } })) {
            if let key = library.shown {
                AchievementsSheet(library: library, key: key, words: words(key), appearance: appearance)
            }
        }
    }
}

/// The published set as a list, unlocked first.
public struct AchievementsList: View {
    private let progress: AchievementProgress
    private let appearance: AchievementsAppearance

    public init(progress: AchievementProgress, appearance: AchievementsAppearance = .standard) {
        self.progress = progress
        self.appearance = appearance
    }

    public var body: some View {
        List(progress.unlockedFirst) { achievement in
            AchievementLine(achievement: achievement, unlocked: progress.isUnlocked(achievement), appearance: appearance)
        }
        .listStyle(.inset)
    }
}

/// One achievement: its badge, title, description and points; locked ones dimmed.
public struct AchievementLine: View {
    private let achievement: Achievement
    private let unlocked: Bool
    private let appearance: AchievementsAppearance

    public init(achievement: Achievement, unlocked: Bool, appearance: AchievementsAppearance = .standard) {
        self.achievement = achievement
        self.unlocked = unlocked
        self.appearance = appearance
    }

    public var body: some View {
        let space = appearance.spacing
        HStack(spacing: space.md) {
            badge
                .frame(width: appearance.badgeSize, height: appearance.badgeSize)
                .clipShape(RoundedRectangle(cornerRadius: appearance.badgeCornerRadius, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(achievement.title).font(.headline)
                Text(achievement.description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: space.md)
            Text(AchievementsWords.points(achievement.points))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, space.xs)
        .opacity(unlocked ? 1 : appearance.lockedOpacity)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(unlocked ? AchievementsWords.unlocked : AchievementsWords.locked))
    }

    /// The badge from media.retroachievements.org, greyed while locked; the placeholder when badges aren't loaded.
    @ViewBuilder private var badge: some View {
        if appearance.loadsBadges {
            AsyncImage(url: achievement.badgeURL(locked: !unlocked)) { image in
                image.resizable().interpolation(.none)
            } placeholder: {
                placeholder
            }
        } else {
            placeholder
        }
    }

    @ViewBuilder private var placeholder: some View {
        if let custom = appearance.placeholder {
            custom(achievement, unlocked)
        } else {
            ZStack {
                Rectangle().fill(.quaternary)
                Image(systemName: unlocked ? appearance.unlockedSymbol : appearance.lockedSymbol).foregroundStyle(.secondary)
            }
        }
    }
}
