# AchievementsKit

RetroAchievements for my Mac apps: one sign-in, a game's achievements and the player's unlocks.
Shared by Attic and the Launcher Plus apps.

- **AchievementsKit**: `AchievementsAccountStore` (sign in and out; the token in the Keychain, never the
  password), `RetroAchievementsClient` (the same `dorequest.php` calls as rcheevos: `login2`, `gameid`,
  `patch`, `unlocks`), `ROMHash` (whole-file MD5, as for Game Boy Advance ROMs) and `AchievementProgress`
  ("12 of 50, 140 of 400 points"). No SwiftUI.
- **AchievementsKitUI**: `AchievementsSignInSection`, the Settings section. Re-exports AchievementsKit.

macOS 14 or later. English and French.

```swift
let client = RetroAchievementsClient(userAgent: RetroAchievementsClient.userAgent(app: "MyApp", version: "1.0"))
let store = AchievementsAccountStore(storage: .init(keychainService: "com.example.myapp.retroachievements"), client: client)

// Settings
Form { AchievementsSignInSection(store: store) }

// Next to Play
if let account = store.account {
    let progress = try await client.progress(hash: try ROMHash.md5(file: rom), account: account)
    Text("\(progress.unlockedCount) of \(progress.published.count)")
}
```

## Softcore and hardcore

Hardcore is only for clients RetroAchievements approved. The section hides its switch unless the app passes
`showsHardcore: true` (Attic does, for RetroArch and the approved emulators).

Earning achievements while playing happens in the game or the emulator, with rcheevos; this kit only signs
in and reads.

## License

MIT. Not affiliated with RetroAchievements.
