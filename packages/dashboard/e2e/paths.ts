import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

export const E2E_DIR = dirname(fileURLToPath(import.meta.url))
export const CREDENTIALS_FILE = resolve(E2E_DIR, '.credentials.json')
export const RAILS_PID_FILE = resolve(E2E_DIR, '.rails.pid')
// Written by global-setup into the (generated, gitignored) dummy app and
// removed in global-teardown — see the comment inside the file it writes.
export const ASYNC_JOBS_INITIALIZER = resolve(
  E2E_DIR,
  '../../../spree/api/spec/dummy/config/initializers/zz_dashboard_e2e_async_jobs.rb',
)
// A third-party integration for the integrations specs to configure. Core
// ships none, and only provider gems the test app does not install register
// one. Written and removed alongside the file above.
export const TEST_INTEGRATION_INITIALIZER = resolve(
  E2E_DIR,
  '../../../spree/api/spec/dummy/config/initializers/zz_dashboard_e2e_integration.rb',
)
// Storefronts for the agentic shopping spec to check, which the test app cannot
// reach. Written and removed alongside the files above.
export const AGENT_STOREFRONTS_INITIALIZER = resolve(
  E2E_DIR,
  '../../../spree/api/spec/dummy/config/initializers/zz_dashboard_e2e_agent_storefronts.rb',
)
// What the slot probes' fields write (src/testing/slot-probes.tsx), permitted
// the way an extension permits its own attributes. Written and removed
// alongside the files above.
export const SLOT_PROBES_INITIALIZER = resolve(
  E2E_DIR,
  '../../../spree/api/spec/dummy/config/initializers/zz_dashboard_e2e_slot_probes.rb',
)
// Lets the E2E server remember idempotency keys. Written and removed alongside
// the files above.
export const IDEMPOTENCY_CACHE_INITIALIZER = resolve(
  E2E_DIR,
  '../../../spree/api/spec/dummy/config/initializers/zz_dashboard_e2e_idempotency_cache.rb',
)
// Quietens the E2E server's logging. Written and removed alongside the files
// above.
export const QUIET_SERVER_INITIALIZER = resolve(
  E2E_DIR,
  '../../../spree/api/spec/dummy/config/initializers/zz_dashboard_e2e_quiet_server.rb',
)
// The first-run setup suite runs its own Rails against its own database, so
// its state files live apart from the main suite's.
export const FIRST_RUN_CREDENTIALS_FILE = resolve(E2E_DIR, '.first-run.json')
export const FIRST_RUN_RAILS_PID_FILE = resolve(E2E_DIR, '.first-run-rails.pid')
