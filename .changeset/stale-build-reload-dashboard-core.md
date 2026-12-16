---
"@spree/dashboard-core": patch
---

Added `installStaleBuildRecovery`, `isStaleBuildError` and `reloadForNewBuild`. `reportCaughtError` now reloads the page into the new build when a lazy chunk fails because a deploy removed it, instead of reporting the error. It reports the error only when the reload is refused: a second failure within 30 seconds, while offline, or when session storage is blocked. On a stale-build error, the route error screen's "Try again" reloads the page.
