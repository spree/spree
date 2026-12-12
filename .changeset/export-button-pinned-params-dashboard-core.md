---
"@spree/dashboard-core": minor
---

Fixed `ExportButton` on lists with pinned params or tabs: a **Current filter** export now holds exactly what the list shows. Before, it sent only the filter chips and the search, so it also held records the list leaves out, such as erased customers on the customers list. `ResourceTable` hands the params it sends with every page, `defaultParams` and the open tab's, to its actions as `pinnedParams`, and `ExportButton` sends the Ransack predicates among them; paging, sorting and `expand` are left out. **All records** is unchanged. `exportSearchParams` and `pinnedRansackParams` are exported for actions that build an export themselves.
