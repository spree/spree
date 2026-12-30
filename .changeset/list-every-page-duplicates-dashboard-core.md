---
"@spree/dashboard-core": patch
---

`listEveryPage` keeps one copy of a record that comes back on two pages because it was added or moved between page reads.
