# AchievementsKit

RetroAchievements sign-in and reading for my Mac apps (Attic, the Launcher Plus apps). See README.md.
A change here reaches every app at its next package update, so keep the API stable and additive.

Shared rules for how every project is laid out and named:
@~/.claude/project-layout.md

- `Sources/AchievementsKit/` no SwiftUI. `RetroAchievementsClient` sends what rcheevos sends (src/api/rc_api_*.c):
  form-encoded POSTs to dorequest.php, "+" encoded, a User-Agent naming the app. Read rcheevos before adding a call.
- `Sources/AchievementsKitUI/` the Settings section; strings in `Resources/Localizable.xcstrings` (English, French).
- Never keep a password; the token goes in the Keychain (FileKit). No strings for people in AchievementsKit: errors
  are cases, the site's own message is kept for logs.
- Softcore by default: the hardcore switch shows only when an app asks, for approved clients.
- Tests never use the network: `FakeSite` answers by request name. `swift build && swift test`, no warnings.
- Repo: matguitarist/AchievementsKit. Release: tag X.Y.Z, `gh release create`; apps take it `from:` a tag.

## Git

Commit after each working change, with a message that says what an app can now do.
