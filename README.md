# AchievementsKit

RetroAchievements for my Mac apps: one sign-in, a game's achievements and the player's unlocks.
Shared by Attic and the Launcher Plus apps.

- **AchievementsKit**: `AchievementsAccountStore` (sign in and out, `checkSignIn()` at launch, `keep(_:)` for a
  token from elsewhere; the token in the Keychain, never the password), `RetroAchievementsClient` (the same
  `dorequest.php` calls as rcheevos: `login2`, `gameid`, `patch`, `unlocks`), `ROMHash` (whole-file MD5, as for
  Game Boy Advance ROMs; `md5(contentsOf:)` off the main actor) and `AchievementProgress` ("12 of 50, 140 of 400
  points"). Errors are `AchievementsError` cases: `rejected` (the site said no, with its words), `network`
  (unreachable, or an HTTP error), `unreadable`, `unknownGame`, `keychain`. No SwiftUI.
- **AchievementsKitUI**: `AchievementsSignInSection` (Settings), and for a launcher's Play page
  `AchievementsLibrary` (each game's progress, read at most every ten minutes, failures per game),
  `AchievementsSummaryRow`, `AchievementsSheet` / `.achievementsSheet`, `AchievementsList` and `AchievementLine`.
  The app gives its words (`AchievementsWords`) and art (`AchievementsAppearance`). Re-exports AchievementsKit.

macOS 14 or later. English and French.

## Add it to an app

SwiftPM (`Package.swift`):

```swift
.package(url: "https://github.com/matguitarist/AchievementsKit", from: "0.2.1"),
// core target (no SwiftUI):
.product(name: "AchievementsKit", package: "AchievementsKit"),
// app target (SwiftUI, re-exports AchievementsKit):
.product(name: "AchievementsKitUI", package: "AchievementsKit"),
```

```swift
let client = RetroAchievementsClient(userAgent: RetroAchievementsClient.userAgent(app: "MyApp", version: "1.0"))
let store = AchievementsAccountStore(storage: .init(keychainService: "com.example.myapp.retroachievements"), client: client)

// At launch: a token the site no longer accepts signs out.
Task { await store.checkSignIn() }

// Settings
Form { AchievementsSignInSection(store: store) }

// Next to Play, by hand
if let account = store.account {
    let progress = try await client.progress(hash: try await ROMHash.md5(contentsOf: rom), account: account)
    Text("\(progress.unlockedCount) of \(progress.published.count)")
}
```

## A launcher's achievements

```swift
let library = AchievementsLibrary<Game>(store: store, fetches: !Store.isOverridden) { $0.retroAchievementsHash }

// Under Play: "2 of 5 achievements · 15 of 100 points", loading, or "Achievements unavailable".
AchievementsSummaryRow(library: library, key: game, words: AchievementsWords(gameName: game.name))

// On the page: the list the row opens.
.achievementsSheet(library) { game in
    AchievementsWords(gameName: game.name, note: String(localized: "Unlocks in softcore, from any emulator."))
}
```

`Key` is what the app shows progress for: its `Game`, or a region when one game has a hash per region.
For snapshots, `library.showSample([...])` with `AchievementProgress.sample(...)` signs in a sample account (give
the store test storage: `Keychain.inMemory` and a defaults suite of its own); `library.reset()` signs out again.
In test runs pass `fetches: false` and an appearance with `loadsBadges = false`, so nothing reaches the site.

## Softcore and hardcore

Hardcore is only for clients RetroAchievements approved. The section hides its switch unless the app passes
`showsHardcore: true` (Attic does, for RetroArch and the approved emulators).

Earning achievements while playing happens in the game or the emulator, with rcheevos; this kit only signs
in and reads.

## License

MIT. Not affiliated with RetroAchievements.
