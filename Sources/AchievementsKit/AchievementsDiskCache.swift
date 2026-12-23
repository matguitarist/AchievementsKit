import FileKit
import Foundation

/// Package-internal disk cache for `AchievementsLibrary`, keyed by `(username, hardcore, romHash)`.
package struct AchievementsDiskCache: Sendable {
    package struct Entry: Codable, Sendable, Equatable {
        package let at: Date
        package let progress: AchievementProgress

        package init(at: Date, progress: AchievementProgress) {
            self.at = at
            self.progress = progress
        }
    }

    private let file: JSONFile<[String: Entry]>

    package init(url: URL) {
        self.file = JSONFile(url, dates: .iso8601, pretty: false)
    }

    package func loadAll() -> [String: Entry] {
        (try? file.load()) ?? [:]
    }

    package func saveAll(_ entries: [String: Entry]) {
        try? file.save(entries)
    }

    package func clear() {
        try? file.remove()
    }

    package static func key(username: String, hardcore: Bool, hash: String) -> String {
        "\(username)\u{0}\(hardcore ? "1" : "0")\u{0}\(hash)"
    }
}
