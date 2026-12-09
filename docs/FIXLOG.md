# Fix log

## 2026-12-09 Settings didn't change after signing in

Symptom: a view showing `store.account` (Play's achievements row, a "Signed in as" line) stayed as it was after
sign-in, sign-out or the hardcore switch until something else redrew it.
Cause: `AchievementsAccountStore.account` read UserDefaults and the Keychain through `Storage.account`, which
Observation can't see, so reading it registered no dependency.
Fix: `account` is built from the observed `username`, `hardcore` and a cached `hasToken`; only the token
itself comes from the Keychain.
Rule: an `@Observable` type's computed properties must read its stored, observed properties; anything read
from UserDefaults, the Keychain or a file is mirrored in a stored property that changes with it.
