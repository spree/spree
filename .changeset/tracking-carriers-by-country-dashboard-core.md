---
"@spree/dashboard-core": minor
---

New `useTrackingCarrierOptions(carriers)` hook for carrier pickers. It takes the list from the tracking carriers endpoint and returns the carrier ids sorted by label, and a `carrierLabel(id)` function. A carrier that shares its name with another gets its country appended, in the admin language, such as "InPost (Poland)" and "InPost (United Kingdom)".
