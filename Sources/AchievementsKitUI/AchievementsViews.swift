import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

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

    var sheetTitleText: Text {
        if let title { Text(title) } else { Text("\(gameName) Achievements", bundle: .module) }
    }

    var rowHelpText: Text {
        if let help { Text(help) } else { Text("Show \(gameName)'s achievements on RetroAchievements", bundle: .module) }
    }

    static func summaryText(_ progress: AchievementProgress) -> Text {
        Text("\(progress.unlockedCount) of \(progress.published.count) achievements · \(progress.unlockedPoints) of \(progress.points) points",
             bundle: .module)
    }

    static func unlockedSummaryText(_ progress: AchievementProgress) -> Text {
        Text("\(progress.unlockedCount) of \(progress.published.count) unlocked · \(progress.unlockedPoints) of \(progress.points) points",
             bundle: .module)
    }

    static func pointsText(_ points: Int) -> Text {
        Text("\(points) pts", bundle: .module)
    }

    /// Every catalog key these views use, for the test that each has its French.
    static let catalogKeys = [
        "%@ Achievements", "Show %@'s achievements on RetroAchievements",
        "%lld of %lld achievements · %lld of %lld points", "%lld of %lld unlocked · %lld of %lld points", "%lld pts",
        "Loading achievements…", "Achievements unavailable", "Done", "Unlocked", "Locked",
        "Refresh achievements", "View on RetroAchievements",
    ]
}

/// The app's art and measures. The defaults are the Launcher Plus apps' (their Space and Radius tokens).
public struct AchievementsAppearance: Sendable {
    public struct Spacing: Sendable {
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
    public var placeholder: (@Sendable (Achievement, _ unlocked: Bool) -> AnyView)?

    public init() {}
    public static var standard: AchievementsAppearance { AchievementsAppearance() }
}

public extension AchievementsError {
    /// The error in the person's language; the site's own words when it gave a reason.
    var message: String { message(locale: .current) }

    /// The error in the given locale; the site's own words when it gave a reason.
    func message(locale: Locale) -> String {
        let bundle = Bundle.module.localizedBundle(for: locale)
        return switch self {
        case .rejected(let reason) where !reason.isEmpty: reason
        case .rejected: String(localized: "RetroAchievements didn't accept that sign-in.", bundle: bundle, locale: locale)
        case .unreadable: String(localized: "RetroAchievements didn't answer as expected. Try again later.", bundle: bundle, locale: locale)
        case .unknownGame: String(localized: "RetroAchievements doesn't know this game.", bundle: bundle, locale: locale)
        case .network(status: nil): String(localized: "Can't reach RetroAchievements. Check your connection and try again.", bundle: bundle, locale: locale)
        case .network: String(localized: "RetroAchievements isn't answering right now. Try again later.", bundle: bundle, locale: locale)
        case .keychain: String(localized: "The sign-in couldn't be kept in the Keychain.", bundle: bundle, locale: locale)
        }
    }
}

extension Bundle {
    func localizedBundle(for locale: Locale) -> Bundle {
        let preferred = Bundle.preferredLocalizations(from: localizations, forPreferences: [locale.identifier])
        for code in preferred {
            if let url = url(forResource: code, withExtension: "lproj"), let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return self
    }
}

private struct AchievementsUserAgentKey: EnvironmentKey {
    static let defaultValue = "AchievementsKit/\(RetroAchievementsClient.kitVersion)"
}

private extension EnvironmentValues {
    var achievementsUserAgent: String {
        get { self[AchievementsUserAgentKey.self] }
        set { self[AchievementsUserAgentKey.self] = newValue }
    }
}

/// Under Play: "2 of 5 achievements · 15 of 100 points", opening the list (it sets `library.shown`). Loading,
/// then "Achievements unavailable" with the reason in its help. Nothing while signed out. Reads the game
/// when it appears and when the account changes.
public struct AchievementsSummaryRow<Key: Hashable>: View {
    @Environment(\.locale) private var locale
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
                    Label {
                        AchievementsWords.summaryText(progress)
                    } icon: {
                        Image(systemName: appearance.symbol)
                    }
                }
                .buttonStyle(.borderless)
                .help(words.rowHelpText)
            } else if library.loading.contains(key) {
                HStack(spacing: appearance.spacing.sm) {
                    ProgressView().controlSize(.small)
                    Text("Loading achievements…", bundle: .module).foregroundStyle(.secondary)
                }
            } else if let failure = library.failure[key] {
                Label {
                    Text("Achievements unavailable", bundle: .module)
                } icon: {
                    Image(systemName: appearance.unavailableSymbol)
                }
                .foregroundStyle(.secondary)
                .help(failure.message(locale: locale))
            }
        }
        .font(.callout)
        .task(id: RefreshID(key: key, username: library.store.username, hardcore: library.store.hardcore)) {
            await library.refresh(key)
        }
    }
}

/// A game's achievements, unlocked first, with their badges, a refresh control, RetroAchievements link, and Done.
public struct AchievementsSheet<Key: Hashable>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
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
        let isLoading = library.loading.contains(key)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: space.md) {
                VStack(alignment: .leading, spacing: space.xs) {
                    words.sheetTitleText.font(.title2.bold())
                    if let progress = library.progress[key] {
                        AchievementsWords.unlockedSummaryText(progress).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: space.md)
                if library.fetches {
                    if isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Task { await library.refresh(key, force: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help(Text("Refresh achievements", bundle: .module))
                        .accessibilityLabel(Text("Refresh achievements", bundle: .module))
                    }
                }
            }
            .padding(space.lg)

            Divider()

            if let progress = library.progress[key] {
                AchievementsList(progress: progress, appearance: appearance)
                    .environment(\.achievementsUserAgent, library.store.client.userAgent)
            } else if isLoading {
                VStack(spacing: space.sm) {
                    ProgressView()
                    Text("Loading achievements…", bundle: .module).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure = library.failure[key] {
                VStack(spacing: space.sm) {
                    Label {
                        Text("Achievements unavailable", bundle: .module)
                    } icon: {
                        Image(systemName: appearance.unavailableSymbol)
                    }
                    .font(.headline)
                    Text(failure.message(locale: locale))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(space.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }

            Divider()

            HStack(spacing: space.md) {
                if let note = words.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: space.md)
                if let gameURL = library.progress[key]?.game.gameURL {
                    Link(destination: gameURL) {
                        Text("View on RetroAchievements", bundle: .module)
                    }
                }
                Button {
                    dismiss()
                } label: {
                    Text("Done", bundle: .module)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(space.lg)
        }
        #if os(macOS)
        .frame(width: appearance.sheetSize.width, height: appearance.sheetSize.height)
        #else
        .frame(idealWidth: appearance.sheetSize.width, idealHeight: appearance.sheetSize.height)
        #endif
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
        .onChange(of: library.store.username) {
            if library.store.account == nil {
                library.shown = nil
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
    @Environment(\.achievementsUserAgent) private var userAgent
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
            AchievementsWords.pointsText(achievement.points)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, space.xs)
        .opacity(unlocked ? 1 : appearance.lockedOpacity)
        .accessibilityElement(children: .combine)
        .accessibilityValue(unlocked ? Text("Unlocked", bundle: .module) : Text("Locked", bundle: .module))
    }

    /// The badge from media.retroachievements.org, greyed while locked; the placeholder when badges aren't loaded.
    @ViewBuilder private var badge: some View {
        if appearance.loadsBadges {
            BadgeImageView(url: achievement.badgeURL(locked: !unlocked), userAgent: userAgent) {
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

// MARK: - Badge Image Loader & Cache

#if canImport(AppKit)
typealias PlatformBadgeImage = NSImage
#elseif canImport(UIKit)
typealias PlatformBadgeImage = UIImage
#endif

final class BadgeImageLoader: @unchecked Sendable {
    static let shared = BadgeImageLoader()

    private let memoryCache = NSCache<NSURL, PlatformBadgeImage>()
    private let transport: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    init(transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil) {
        memoryCache.countLimit = 256
        if let transport {
            self.transport = transport
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 32 * 1024 * 1024)
            configuration.requestCachePolicy = .returnCacheDataElseLoad
            let session = URLSession(configuration: configuration)
            self.transport = { request in try await session.data(for: request) }
        }
    }

    func cachedImage(for url: URL) -> PlatformBadgeImage? {
        memoryCache.object(forKey: url as NSURL)
    }

    func loadImage(from url: URL, userAgent: String) async -> PlatformBadgeImage? {
        if let cached = cachedImage(for: url) { return cached }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .returnCacheDataElseLoad
        do {
            let (data, response) = try await transport(request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            let image: PlatformBadgeImage? = await Task.detached { PlatformBadgeImage(data: data) }.value
            if let image {
                memoryCache.setObject(image, forKey: url as NSURL)
            }
            return image
        } catch {
            return nil
        }
    }
}

private struct BadgeImageView<Placeholder: View>: View {
    let url: URL
    let userAgent: String
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var loadedImage: PlatformBadgeImage?

    private struct LoadKey: Equatable {
        let url: URL
        let userAgent: String
    }

    var body: some View {
        let image = loadedImage ?? BadgeImageLoader.shared.cachedImage(for: url)
        Group {
            if let image {
                platformImage(image)
                    .resizable()
                    .interpolation(.none)
            } else {
                placeholder()
            }
        }
        .task(id: LoadKey(url: url, userAgent: userAgent)) {
            loadedImage = await BadgeImageLoader.shared.loadImage(from: url, userAgent: userAgent)
        }
    }

    private func platformImage(_ image: PlatformBadgeImage) -> Image {
        #if canImport(AppKit)
        Image(nsImage: image)
        #elseif canImport(UIKit)
        Image(uiImage: image)
        #endif
    }
}
