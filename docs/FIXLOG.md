# Fix log

## 2026-12-09 No connection read as a refused sign-in

Symptom: signing in offline showed "The Internet connection appears to be offline." where the site's refusal goes,
as if RetroAchievements had said no; an HTTP 503 page read as "didn't answer as expected".
Cause: `AchievementsAccountStore.signIn` turned any non-`AchievementsError` (a raw `URLError` from the client)
into `.rejected(localizedDescription)`, and the client never looked at the HTTP status.
Fix: `AchievementsError.network(status:)` and `.keychain`; `RetroAchievementsClient` checks the status (a refusal
in the body still wins, as in rcheevos) and throws only `AchievementsError` or `CancellationError`. The
`httpTransport:` initializer lets tests answer with a status.
Rule: a kit throws its own error cases only; map every lower-level failure (URLError, an HTTP status, the
Keychain) to a case at the boundary, and never file a failure under a case that means something else.

## 2026-12-09 Settings didn't change after signing in

Symptom: a view showing `store.account` (Play's achievements row, a "Signed in as" line) stayed as it was after
sign-in, sign-out or the hardcore switch until something else redrew it.
Cause: `AchievementsAccountStore.account` read UserDefaults and the Keychain through `Storage.account`, which
Observation can't see, so reading it registered no dependency.
Fix: `account` is built from the observed `username`, `hardcore` and a cached `hasToken`; only the token
itself comes from the Keychain.
Rule: an `@Observable` type's computed properties must read its stored, observed properties; anything read
from UserDefaults, the Keychain or a file is mirrored in a stored property that changes with it.
