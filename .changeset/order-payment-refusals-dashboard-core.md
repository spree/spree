---
"@spree/dashboard-core": minor
---

`useResourceMutation` takes `refreshOnError`, which refreshes the `invalidate` queries after a failure too, for actions whose refusal still changes the record, such as a declined charge that leaves the payment failed.
