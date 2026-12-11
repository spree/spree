---
"@spree/admin-sdk": minor
---

Added `orders.activities` and `customers.activities` (`list`, `create`, `update`, `delete`) and the `Activity` type: the entries on an order's or a customer's timeline, and the comments staff leave on it. An entry names its `kind` (the event that recorded it, or `comment`), its `category`, who did it (`actor_id`, `actor_type`, expandable as `actor`), a few `details`, and on an order the `order_change` it records, expandable with its actions. Only a comment's author can update it, until `editable_until`, or delete it. `Actor` has an `avatar_url`, and an expanded actor such as `requested_by` or `canceler` is typed as `null` when no one acted.
