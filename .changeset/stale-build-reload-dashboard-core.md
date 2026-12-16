---
"@spree/dashboard-core": patch
---

Added `installStaleBuildRecovery`, `isStaleBuildError`, `isReloadingForNewBuild` and `reloadForNewBuild`. When a lazy chunk fails because a deploy removed it, the page now reloads into the new build, from Vite's preload error or from the route error screen. `reportCaughtError` skips that error while the reload is under way, but never starts a reload itself, so a failing extension slot or plugin page cannot restart the panel. A reload is refused within 30 seconds of the last one, while offline, or when session storage is blocked. A reload that a leave-page prompt cancels lapses after 5 seconds, and errors are reported again from then on. On a stale-build error, "Try again" reloads the page.
