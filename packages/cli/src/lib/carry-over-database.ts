import fs from 'node:fs'
import path from 'node:path'
import pc from 'picocolors'
import {
  CLAIM_FOR_DEVELOPMENT_SQL,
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
 * - `new`: there is nothing to copy, or `--fresh` asked for an empty one.
 */
export type CarryOver = 'copied' | 'kept' | 'new'

export interface CarryOverOptions {
  /** Absolute path of the API directory, whose `db/migrate` names what the code can run. */
  apiPath: string
  composeFile: string
  fresh: boolean
}

/** Raised when copying would leave the data and the code out of step. */
export class CarryOverError extends Error {}

/**
 * Copy the prebuilt stack's database into the development database the dev
 * compose reads. Never touches the source, and never replaces a development
 * database that is already there.
 */
export async function carryOverDatabase(
  projectDir: string,
  { apiPath, composeFile, fresh }: CarryOverOptions,
): Promise<CarryOver> {
  if (fresh) return 'new'

  const source = sourceDatabase(projectDir)
  await dockerCompose(['-f', composeFile, 'up', '-d', '--wait', 'postgres'], projectDir, {
    stdio: 'inherit',
  })

  const databases = lines(await psql(projectDir, composeFile, 'postgres', DATABASE_NAMES))
  if (databases.includes(DEVELOPMENT_DATABASE)) return 'kept'
  if (!databases.includes(source)) return 'new'

  const migrated = await migratedVersions(projectDir, composeFile, source)
  // A database the app never booted against has nothing worth carrying over.
  if (migrated.length === 0) return 'new'

  const known = migrationVersions(apiPath)
  const unknown = migrated.filter((version) => !known.has(version))
  if (unknown.length > 0) {
    throw new CarryOverError(
      [
        `The current database was migrated by a newer Spree than ${pc.bold(`./${path.basename(apiPath)}`)} contains:`,
        `${unknown.length} of its migrations are not in ./${path.basename(apiPath)}/db/migrate, so the older code cannot run on a copy of it.`,
        `Run ${pc.bold('spree eject --fresh')} to eject with a new, empty development database.`,
        `The current database stays where it is, as ${source}.`,
      ].join('\n'),
    )
  }

  console.log(`${pc.bold(`Copying ${source} to ${DEVELOPMENT_DATABASE}...`)}\n`)

  // Postgres copies a database only while nothing else is connected to it.
  await stopAppServices(projectDir)
  await psql(projectDir, composeFile, 'postgres', [
    `SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${source}' AND pid <> pg_backend_pid()`,
    `CREATE DATABASE "${DEVELOPMENT_DATABASE}" TEMPLATE "${source}"`,
  ])
  await psql(projectDir, composeFile, DEVELOPMENT_DATABASE, [CLAIM_FOR_DEVELOPMENT_SQL])

  return 'copied'
}

const DATABASE_NAMES = ['SELECT datname FROM pg_database WHERE NOT datistemplate']

// A name is interpolated into SQL, so only a plain identifier is accepted;
// anything else falls back to the name the starter ships.
const DATABASE_URL_NAME = /^\s*DATABASE_URL:\s*["']?[^\s"'#]*\/([A-Za-z0-9_]+)["']?\s*(?:#.*)?$/m

function sourceDatabase(projectDir: string): string {
  try {
    const compose = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    return compose.match(DATABASE_URL_NAME)?.[1] ?? DEFAULT_SOURCE_DATABASE
  } catch {
    return DEFAULT_SOURCE_DATABASE
  }
}

async function migratedVersions(
  projectDir: string,
  composeFile: string,
  database: string,
): Promise<string[]> {
  const hasTable = await psql(projectDir, composeFile, database, [
    `SELECT to_regclass('public.${MIGRATIONS_TABLE}') IS NOT NULL`,
  ])
  if (hasTable.trim() !== 't') return []

  return lines(await psql(projectDir, composeFile, database, [MIGRATED_VERSIONS_SQL]))
}

// Every service but postgres, from the compose that is running now. The dev
// stack replaces them all at the end of the eject anyway.
async function stopAppServices(projectDir: string): Promise<void> {
  const { stdout } = await dockerCompose(['config', '--services'], projectDir)
  const services = lines(String(stdout)).filter((service) => service !== 'postgres')
  if (services.length === 0) return

  await dockerCompose(['stop', ...services], projectDir, { stdio: 'inherit' })
}

async function psql(
  projectDir: string,
  composeFile: string,
  database: string,
  statements: string[],
): Promise<string> {
  const { stdout } = await dockerCompose(
    [
      '-f',
      composeFile,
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
