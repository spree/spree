// The only place the CLI speaks Rails. Commands say what they want (a console,
// a task, a migration) and this module says how the backend does it, so
// changing the backend means changing this file rather than every command.
// See docs/plans/6.0-backend-agnostic-cli.md.

import fs from 'node:fs'
import path from 'node:path'

/** A task by its full backend name, e.g. `db:seed` or `spree:cli:create_admin`. */
export function backendTaskCommand(task: string, args: string[] = []): string[] {
  return railsCommand([task, ...args])
}

/** A Spree maintenance task, named without its `spree:` namespace (`search:reindex`). */
export function spreeTask(name: string): string {
  return `spree:${name}`
}

export function taskCommand(name: string, args: string[] = []): string[] {
  return backendTaskCommand(spreeTask(name), args)
}

export const CONSOLE = railsCommand(['console'])

export const SEED_TASK = 'db:seed'

export const MIGRATE = railsCommand([spreeTask('install:migrations'), 'db:migrate'])

// Inside an image the migrations are already in the app; a copy from the gems
// would be lost on the next deploy.
export const APPLY_MIGRATIONS = railsCommand(['db:migrate'])

export const MIGRATE_STATUS = backendTaskCommand('db:migrate:status')

export const DATABASE_RESET = railsCommand([
  'db:drop',
  'db:create',
  spreeTask('install:migrations'),
  'db:migrate',
  SEED_TASK,
])

export const UPGRADE = taskCommand('upgrade')

export const PREPARE_DATABASE = backendTaskCommand('db:prepare')

// What `spree eject` has to know about the backend's database to copy the
// prebuilt stack's data into the development database.

/** The table that records which migrations a database has run. */
export const MIGRATIONS_TABLE = 'schema_migrations'

export const MIGRATED_VERSIONS_SQL = `SELECT version FROM ${MIGRATIONS_TABLE}`

// A copy of the prebuilt stack's database still says it belongs to the
// production environment, and the backend refuses to reset or drop it until
// that record is corrected.
export const ENVIRONMENT_TABLE = 'ar_internal_metadata'

export const CLAIM_FOR_DEVELOPMENT_SQL = `UPDATE ${ENVIRONMENT_TABLE} SET value = 'development', updated_at = now() WHERE key = 'environment'`

/** The versions of the migrations the code under `apiPath` can run. */
export function migrationVersions(apiPath: string): Set<string> {
  const dir = path.join(apiPath, 'db', 'migrate')
  if (!fs.existsSync(dir)) return new Set()

  return new Set(
    fs
      .readdirSync(dir)
      .map((file) => file.match(/^(\d+)_.+\.rb$/)?.[1])
      .filter((version): version is string => Boolean(version)),
  )
}

export const TEST_ENV = { RAILS_ENV: 'test' }

// Creates the test database first, so the suite runs on a fresh project; the
// test helper loads the schema into it. Not `db:prepare`, which would seed a
// newly created database. VERBOSE=false silences "already exists" while a real
// failure still prints and stops the run.
export function testCommand(args: string[]): string[] {
  return [
    'sh',
    '-c',
    'VERBOSE=false bin/rails db:create && exec bundle exec rspec "$@"',
    'spree test',
    ...args,
  ]
}

export function rollbackCommand(steps?: number, args: string[] = []): string[] {
  return backendTaskCommand('db:rollback', [...(steps ? [`STEP=${steps}`] : []), ...args])
}

export function addPackageCommand(name: string): string[] {
  return bundleCommand(['add', name])
}

export function updatePackagesCommand(names: string[]): string[] {
  return bundleCommand(['update', ...names])
}

export const LIST_PACKAGES = bundleCommand(['list', '--name-only'])

export const INSTALL_PACKAGES = bundleCommand(['install'])

export const LIST_GENERATORS = railsCommand(['generate', '--help'])

/** The install generator an extension ships, e.g. `spree_stripe:install`. */
export function extensionInstallGenerator(name: string): string {
  return `${name}:install`
}

export function runGeneratorCommand(generator: string, args: string[] = []): string[] {
  return railsCommand(['generate', generator, ...args])
}

// The raw tools, used directly only by the deprecated pass-through commands
// (`spree rails`, `spree rake`, `spree bundle`, `spree routes`).

export function railsCommand(args: string[]): string[] {
  return ['bin/rails', ...args]
}

export function rakeCommand(args: string[]): string[] {
  return ['bin/rake', ...args]
}

export function bundleCommand(args: string[]): string[] {
  return ['bundle', ...args]
}

export function routesCommand(args: string[]): string[] {
  return railsCommand(['routes', ...args])
}
