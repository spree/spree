---
"@spree/dashboard-core": minor
---

Added `activityRegistry`, where a plugin registers how a timeline shows a kind of entry it records on the server (`kind`, an optional `subjectType`, a `Summary` and optional `Details` and `icon`), with `useActivityKinds` and `findActivityKind` to read it. Added `formatStoreTime`, which formats a time in the store's zone with any date-fns pattern; `formatStoreDateTime` and `formatStoreDate` now write month and day names in the admin's language. Added `ActivityTimeline`, the timeline section of an order's or a customer's page with its comment box, and `useActivityTimeline` for an entry renderer that needs the record it sits on; the `useActivities`, `useCreateComment`, `useUpdateComment` and `useDeleteComment` hooks behind it; and `ActorLabel` and `ActorAvatar`, which show the staff member or API key that did something. Added `submitOnModEnter`, a textarea's `onKeyDown` that submits its form on Cmd+Enter (Ctrl+Enter off a Mac).
