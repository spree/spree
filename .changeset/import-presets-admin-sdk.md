---
"@spree/admin-sdk": minor
---

Added `client.imports.update(id, params)`, which changes an import while it is in `mapping` (its `preset`, `options`, `skip_events`, `update_existing` and column `mappings`) without starting it, and `client.imports.presets({ type })`, which lists the platform exports an import type recognises. An `Import` now carries its `preset`, `options`, `available_options`, `skip_events`, `update_existing`, `previous_import_id`, `skipped_rows_count`, and the file scan's `scan`, `scan_values`, `preflight_problems` and `preflight_sample`. `ImportCreateParams` takes `preset`, `options`, `skip_events` and `update_existing`.
