import fs from 'node:fs'
import path from 'node:path'
import pc from 'picocolors'
import {
  CLAIM_FOR_DEVELOPMENT_SQL,
  ENVIRONMENT_TABLE,
  MIGRATED_VERSIONS_SQL,
  MIGRATIONS_TABLE,
  migrationVersions,
} from '../backend.js'
import { dockerCompose } from '../docker.js'

// The prebuilt-image compose and the dev compose run the same postgres
// service on the same volume, under two database names. Ejecting used to start
// the second one empty, so the admin account, the catalog and the API keys
// were gone until someone recreated them.
export const DEVELOPMENT_DATABASE = 'spree_development'
const DEFAULT_SOURCE_DATABASE = 'spree_production'

/**
 * - `copied`: the development database is a copy of the prebuilt stack's.
 * - `kept`: a development database already existed, from an earlier eject.
 *   It is never replaced, whatever was asked for.
 * - `new`: there is no development database yet, and nothing to copy or the
 *   developer chose to start empty.
 */
export type CarryOver = 'copied' | 'kept' | 'new'

/** Bring the current data along, or start with an empty database. */
export type DataChoice = 'copy' | 'fresh'

export interface CarryOverOptions {
  /** Absolute path of the API directory, whose `db/migrate` names what the code can run. */
  apiPath: string
  /**
   * What to do with the current data. A function is called only when there is
   * data that can be copied, so the developer is never asked a question whose
   * answer changes nothing.
   */
  data: DataChoice | ((source: string) => Promise<DataChoice>)
}

/** Raised when the data cannot be carried over; the message says what to do next. */
export class CarryOverError extends Error {}

/**
 * Copy the prebuilt stack's database into the development database the dev
 * compose reads. Never touches the source, and never replaces a development
 * database that is already there.
 *
 * Runs against the compose that is active now, so an eject this refuses has
 * changed nothing about the running stack.
 */
export async function carryOverDatabase(
  projectDir: string,
  { apiPath, data }: CarryOverOptions,
): Promise<CarryOver> {
  const source = sourceDatabase(projectDir)
  await dockerCompose(['up', '-d', '--wait', 'postgres'], projectDir, { stdio: 'inherit' })

  const api = `./${path.basename(apiPath)}`
  const known = migrationVersions(apiPath)
  const unknownTo = (migrated: string[]) => migrated.filter((version) => !known.has(version))

  const databases = lines(await psql(projectDir, 'postgres', DATABASE_NAMES))
  if (databases.includes(DEVELOPMENT_DATABASE)) {
    // Kept, so the code has to be able to run on it too. Starting fresh would
    // keep it as well, so it is no way out of this one.
    const unknown = unknownTo(await migratedVersions(projectDir, DEVELOPMENT_DATABASE))
    if (unknown.length > 0) {
      throw new CarryOverError(
        [
          `A ${DEVELOPMENT_DATABASE} database is left from an earlier eject, and it was migrated by a newer Spree than ${pc.bold(api)} contains:`,
          `${unknown.length} of its migrations are not in ${api}/db/migrate, so the older code cannot run on it.`,
          `Nothing was changed. Move ${api} to that Spree version, or remove the database and run ${pc.bold('spree eject')} again:`,
          pc.bold(`docker compose exec postgres dropdb -U postgres ${DEVELOPMENT_DATABASE}`),
        ].join('\n'),
      )
    }
    // An eject interrupted right after the copy left it marked as production.
    await claimForDevelopment(projectDir)
    return 'kept'
  }
  if (data === 'fresh' || !databases.includes(source)) return 'new'

  const migrated = await migratedVersions(projectDir, source)
  // A database the app never booted against has nothing worth carrying over.
  if (migrated.length === 0) return 'new'

  const unknown = unknownTo(migrated)
  if (unknown.length > 0) {
    throw new CarryOverError(
      [
        `The current database was migrated by a newer Spree than ${pc.bold(api)} contains:`,
        `${unknown.length} of its migrations are not in ${api}/db/migrate, so the older code cannot run on a copy of it.`,
        `Run ${pc.bold('spree eject --fresh')} to eject with a new, empty development database.`,
        `The current database stays where it is, as ${source}.`,
      ].join('\n'),
    )
  }

  if (typeof data === 'function' && (await data(source)) === 'fresh') return 'new'

  console.log(`${pc.bold(`Copying ${source} to ${DEVELOPMENT_DATABASE}...`)}\n`)

  // Postgres copies a database only while nothing else is connected to it.
  await stopAppServices(projectDir)
  try {
    await psql(projectDir, 'postgres', [
      `SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${source}' AND pid <> pg_backend_pid()`,
      `CREATE DATABASE "${DEVELOPMENT_DATABASE}" TEMPLATE "${source}"`,
    ])
  } catch (error) {
    throw new CarryOverError(
      [
        `Could not copy ${source} to ${DEVELOPMENT_DATABASE}: ${error instanceof Error ? error.message : String(error)}`,
        `Your data is untouched, and the project was stopped to make the copy: start it again with ${pc.bold('spree dev')}.`,
        `Close anything else connected to the database and run ${pc.bold('spree eject')} again, or run ${pc.bold('spree eject --fresh')} to eject with a new, empty development database.`,
      ].join('\n'),
    )
  }
  await claimForDevelopment(projectDir)

  return 'copied'
}

async function claimForDevelopment(projectDir: string): Promise<void> {
  if (!(await hasTable(projectDir, DEVELOPMENT_DATABASE, ENVIRONMENT_TABLE))) return

  await psql(projectDir, DEVELOPMENT_DATABASE, [CLAIM_FOR_DEVELOPMENT_SQL])
}

async function hasTable(projectDir: string, database: string, table: string): Promise<boolean> {
  const answer = await psql(projectDir, database, [
    `SELECT to_regclass('public.${table}') IS NOT NULL`,
  ])
  return answer.trim() === 't'
}

const DATABASE_NAMES = ['SELECT datname FROM pg_database WHERE NOT datistemplate']

// A name is interpolated into SQL, so only a plain identifier is accepted;
// anything else falls back to the name the starter ships.
const DATABASE_URL_NAME =
  /^\s*DATABASE_URL:\s*["']?[^\s"'#?]*\/([A-Za-z0-9_]+)(?:\?[^\s"'#]*)?["']?\s*(?:#.*)?$/m

function sourceDatabase(projectDir: string): string {
  try {
    const compose = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    return compose.match(DATABASE_URL_NAME)?.[1] ?? DEFAULT_SOURCE_DATABASE
  } catch {
    return DEFAULT_SOURCE_DATABASE
  }
}

async function migratedVersions(projectDir: string, database: string): Promise<string[]> {
  if (!(await hasTable(projectDir, database, MIGRATIONS_TABLE))) return []

  return lines(await psql(projectDir, database, [MIGRATED_VERSIONS_SQL]))
}

// Every service but postgres, from the compose that is running now. The dev
// stack replaces them all at the end of the eject anyway.
async function stopAppServices(projectDir: string): Promise<void> {
  const { stdout } = await dockerCompose(['config', '--services'], projectDir)
  const services = lines(String(stdout)).filter((service) => service !== 'postgres')
  if (services.length === 0) return

  await dockerCompose(['stop', ...services], projectDir, { stdio: 'inherit' })
}

async function psql(projectDir: string, database: string, statements: string[]): Promise<string> {
  const { stdout } = await dockerCompose(
    [
      'exec',
      '-T',
      'postgres',
      'psql',
      '-U',
      'postgres',
      '-d',
      database,
      '-v',
      'ON_ERROR_STOP=1',
      '-tA',
      ...statements.flatMap((statement) => ['-c', statement]),
    ],
    projectDir,
  )
  return String(stdout)
}

function lines(output: string): string[] {
  return output
    .split('\n')
    .map((line) => line.trim())
    .filter(Boolean)
}
