---
"@spree/cli": minor
---

`spree generate migration` now runs `spree:migration` on a project on Spree 6.1 or later. A reference it adds gets no database foreign key, so it no longer points at a table without the `spree_` prefix, and a reference added to an existing table allows null. Projects on an earlier Spree keep Rails' own migration generator.
