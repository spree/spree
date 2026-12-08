---
"@spree/dashboard-ui": patch
---

Added `StableLabel`, a button label that keeps its width when its text changes, and `EmptySkeleton`, a loading placeholder the size of an `Empty`. `FormSaveButton` no longer changes width while saving, `TagList` shows three tags and a "+N" badge by default (`max`), and `ProductIdentity` wraps long names to two lines. The shell respects the notch, skips the tap highlight and double-tap delay on phones, and `ThemeProvider` sets the browser's `theme-color`.
