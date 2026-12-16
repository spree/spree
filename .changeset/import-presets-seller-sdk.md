---
"@spree/seller-sdk": minor
---

Added `client.imports.update(id, params)`, which changes an import while it is in `mapping` (its `preset`, `options`, `update_existing` and column `mappings`) without starting it, and `client.imports.presets({ type })`, which lists the platform exports a seller can import products from. An `Import` now carries its `preset`, `options`, `available_options`, `update_existing`, `previous_import_id`, `skipped_rows_count`, and the file scan's `scan`, `scan_values`, `preflight_problems` and `preflight_sample`. `ImportCreateParams` takes `preset`, `options` and `update_existing`. `ImportRowStatus` includes `skipped`, and import rows can be filtered on it.
