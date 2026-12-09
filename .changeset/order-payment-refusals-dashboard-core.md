---
"@spree/dashboard-core": minor
---

`useResourceMutation` now refreshes its `invalidate` queries after a failure too, unless the failure is a field-level validation error. A refusal can still change the record: a declined charge leaves the payment failed, and the page now shows it without a reload.
