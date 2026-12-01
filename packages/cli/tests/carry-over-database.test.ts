import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { dockerCompose } from '../src/docker'
import {
  CarryOverError,
  type CarryOverOptions,
  carryOverDatabase,
} from '../src/lib/carry-over-database'

vi.mock('../src/docker', () => ({
  dockerCompose: vi.fn(),
}))

const PREBUILT_COMPOSE = `x-app: &app
  image: ghcr.io/spree/spree:latest
  environment:
    DATABASE_URL: postgres://postgres@postgres:5432/spree_production

services:
  web:
    <<: *app
`

interface Postgres {
  databases: string[]
  /** Versions in the source database's migrations table, or null when it has none. */
  migrated: string[] | null
  services: string[]
  copyFails?: boolean
}

let projectDir: string
let postgres: Postgres

// Answers each compose call the way the stack would, from the state above.
function stubDocker(): void {
  vi.mocked(dockerCompose).mockImplementation((async (args: string[]) => {
    const sql = args.filter((_arg, index) => args[index - 1] === '-c').join('\n')
    let stdout = ''
    if (args.includes('config')) stdout = postgres.services.join('\n')
    else if (sql.includes('FROM pg_database')) stdout = postgres.databases.join('\n')
    else if (sql.includes('to_regclass') && sql.includes('schema_migrations'))
      stdout = postgres.migrated ? 't' : 'f'
    else if (sql.includes('to_regclass')) stdout = 't'
    else if (sql.includes('CREATE DATABASE') && postgres.copyFails)
      throw new Error('source database "spree_production" is being accessed by other users')
    else if (sql.includes('SELECT version')) stdout = (postgres.migrated ?? []).join('\n')
    return { stdout }
  }) as never)
}

function makeProject(
  compose = PREBUILT_COMPOSE,
  migrations = ['20240101000000', '20250202000000'],
) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-carry-over-test-'))
  fs.mkdirSync(path.join(dir, 'server', 'db', 'migrate'), { recursive: true })
  for (const version of migrations) {
    fs.writeFileSync(path.join(dir, 'server', 'db', 'migrate', `${version}_change.spree.rb`), '')
  }
  fs.writeFileSync(path.join(dir, 'docker-compose.yml'), compose)
  return dir
}

function carryOver(data: CarryOverOptions['data'] = 'copy') {
  return carryOverDatabase(projectDir, {
    apiPath: path.join(projectDir, 'server'),
    data,
  })
}

/** Every SQL statement sent to postgres, in order. */
function statements(): string[] {
  return vi
    .mocked(dockerCompose)
    .mock.calls.flatMap(([args]) => args.filter((_arg, index) => args[index - 1] === '-c'))
}

function callIndex(matches: (args: string[]) => boolean): number {
  return vi.mocked(dockerCompose).mock.calls.findIndex(([args]) => matches(args))
}

describe('carryOverDatabase', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    postgres = {
      databases: ['postgres', 'spree_production'],
      migrated: ['20240101000000', '20250202000000'],
      services: ['postgres', 'web', 'worker', 'mailpit'],
    }
    stubDocker()
    vi.spyOn(console, 'log').mockImplementation(() => {})
  })

  afterEach(() => {
    vi.restoreAllMocks()
    if (projectDir) {
      fs.rmSync(projectDir, { recursive: true, force: true })
      projectDir = ''
    }
  })

  it('copies the prebuilt database and claims the copy for development', async () => {
    projectDir = makeProject()

    await expect(carryOver()).resolves.toBe('copied')

    expect(statements()).toEqual(
      expect.arrayContaining([
        'CREATE DATABASE "spree_development" TEMPLATE "spree_production"',
        expect.stringContaining("SET value = 'development'"),
      ]),
    )
  })

  // Postgres refuses to copy a database that anything else is connected to.
  it('stops every service but postgres before copying', async () => {
    projectDir = makeProject()

    await carryOver()

    const stop = callIndex((args) => args[0] === 'stop')
    expect(vi.mocked(dockerCompose).mock.calls[stop][0]).toEqual([
      'stop',
      'web',
      'worker',
      'mailpit',
    ])
    expect(stop).toBeLessThan(
      callIndex((args) => args.some((arg) => arg.startsWith('CREATE DATABASE'))),
    )
    expect(statements()).toEqual(
      expect.arrayContaining([expect.stringContaining('pg_terminate_backend(pid)')]),
    )
  })

  it('reads the source database name from the prebuilt compose', async () => {
    projectDir = makeProject(PREBUILT_COMPOSE.replace('spree_production', 'shop_live'))
    postgres.databases = ['postgres', 'shop_live']

    await expect(carryOver()).resolves.toBe('copied')

    expect(statements()).toContain('CREATE DATABASE "spree_development" TEMPLATE "shop_live"')
  })

  // The name goes into SQL, so anything but a plain identifier is not used.
  it('does not use a database name that is not a plain identifier', async () => {
    projectDir = makeProject(
      PREBUILT_COMPOSE.replace('spree_production', 'shop"; DROP DATABASE x; --'),
    )

    await expect(carryOver()).resolves.toBe('copied')

    expect(statements()).toContain(
      'CREATE DATABASE "spree_development" TEMPLATE "spree_production"',
    )
    expect(statements().join('\n')).not.toContain('DROP DATABASE')
  })

  // An eject interrupted right after the copy left it marked as production.
  it('keeps a development database that already exists, and claims it for development', async () => {
    projectDir = makeProject()
    postgres.databases.push('spree_development')

    await expect(carryOver()).resolves.toBe('kept')

    expect(statements().join('\n')).not.toContain('CREATE DATABASE')
    expect(statements()).toEqual(
      expect.arrayContaining([expect.stringContaining("SET value = 'development'")]),
    )
    expect(callIndex((args) => args[0] === 'stop')).toBe(-1)
  })

  // --fresh keeps the same database, so the message must not offer it.
  it('refuses a kept development database that is newer than ./server', async () => {
    projectDir = makeProject()
    postgres.databases.push('spree_development')
    postgres.migrated = ['20240101000000', '20260303000000']

    const error = await carryOver().catch((caught: unknown) => caught)

    expect(error).toBeInstanceOf(CarryOverError)
    expect((error as Error).message).toContain('dropdb -U postgres spree_development')
    expect((error as Error).message).not.toContain('--fresh')
    expect(statements().join('\n')).not.toContain("SET value = 'development'")
  })

  // The checks must not change the running stack, so they never name the dev compose.
  it('reads the stack that is running now, not the dev compose', async () => {
    projectDir = makeProject()

    await carryOver()

    for (const [args] of vi.mocked(dockerCompose).mock.calls) expect(args).not.toContain('-f')
  })

  it('says how to recover when the copy fails after the project was stopped', async () => {
    projectDir = makeProject()
    postgres.copyFails = true

    const error = await carryOver().catch((caught: unknown) => caught)

    expect(error).toBeInstanceOf(CarryOverError)
    expect((error as Error).message).toContain('being accessed by other users')
    expect((error as Error).message).toContain('spree dev')
    expect((error as Error).message).toContain('spree eject --fresh')
    expect(statements().join('\n')).not.toContain("SET value = 'development'")
  })

  it('reads the database name from a URL that carries options', async () => {
    projectDir = makeProject(
      PREBUILT_COMPOSE.replace('spree_production', 'shop_live?sslmode=disable'),
    )
    postgres.databases = ['postgres', 'shop_live']

    await expect(carryOver()).resolves.toBe('copied')

    expect(statements()).toContain('CREATE DATABASE "spree_development" TEMPLATE "shop_live"')
  })

  it.each([
    ['there is no prebuilt database', () => (postgres.databases = ['postgres'])],
    ['the prebuilt database was never migrated', () => (postgres.migrated = null)],
    ['the prebuilt database has run no migrations', () => (postgres.migrated = [])],
  ])('starts a new database when %s', async (_case, arrange) => {
    projectDir = makeProject()
    arrange()

    await expect(carryOver()).resolves.toBe('new')

    expect(statements().join('\n')).not.toContain('CREATE DATABASE')
  })

  it('copies nothing when asked for a fresh database', async () => {
    projectDir = makeProject()

    await expect(carryOver('fresh')).resolves.toBe('new')

    expect(statements().join('\n')).not.toContain('CREATE DATABASE')
    expect(callIndex((args) => args[0] === 'stop')).toBe(-1)
  })

  describe('when the developer is asked', () => {
    it('asks about the database that would be copied, and copies on "copy"', async () => {
      projectDir = makeProject()
      const ask = vi.fn().mockResolvedValue('copy')

      await expect(carryOver(ask)).resolves.toBe('copied')

      expect(ask).toHaveBeenCalledWith('spree_production')
    })

    // Asked before anything is stopped, so declining leaves the project running.
    it('starts a new database on "fresh", without stopping the project', async () => {
      projectDir = makeProject()

      await expect(carryOver(vi.fn().mockResolvedValue('fresh'))).resolves.toBe('new')

      expect(statements().join('\n')).not.toContain('CREATE DATABASE')
      expect(callIndex((args) => args[0] === 'stop')).toBe(-1)
    })

    // A question whose answer changes nothing is not asked.
    it.each([
      ['there is nothing to copy', () => (postgres.databases = ['postgres'])],
      ['the database was never migrated', () => (postgres.migrated = null)],
      ['a development database is kept', () => postgres.databases.push('spree_development')],
    ])('does not ask when %s', async (_case, arrange) => {
      projectDir = makeProject()
      arrange()
      const ask = vi.fn()

      await carryOver(ask)

      expect(ask).not.toHaveBeenCalled()
    })

    it('does not ask when the data is too new for ./server to run', async () => {
      projectDir = makeProject()
      postgres.migrated = ['20240101000000', '20260303000000']
      const ask = vi.fn()

      await expect(carryOver(ask)).rejects.toBeInstanceOf(CarryOverError)

      expect(ask).not.toHaveBeenCalled()
    })
  })

  // --fresh skips the copy; it never empties a database that is already there.
  it('keeps an existing development database even when asked for a fresh one', async () => {
    projectDir = makeProject()
    postgres.databases.push('spree_development')

    await expect(carryOver('fresh')).resolves.toBe('kept')

    expect(statements().join('\n')).not.toContain('CREATE DATABASE')
  })

  // A project whose image was upgraded has a database newer than ./server,
  // and the older code cannot run on a copy of it.
  it('refuses to copy a database migrated by a newer Spree than ./server has', async () => {
    projectDir = makeProject()
    postgres.migrated = ['20240101000000', '20250202000000', '20260303000000']

    const error = await carryOver().catch((caught: unknown) => caught)

    expect(error).toBeInstanceOf(CarryOverError)
    expect((error as Error).message).toContain('spree eject --fresh')
    expect((error as Error).message).toContain('1 of its migrations')
    expect(statements().join('\n')).not.toContain('CREATE DATABASE')
    expect(callIndex((args) => args[0] === 'stop')).toBe(-1)
  })

  it('copies when ./server has migrations the database has not run yet', async () => {
    projectDir = makeProject(PREBUILT_COMPOSE, [
      '20240101000000',
      '20250202000000',
      '20260303000000',
    ])

    await expect(carryOver()).resolves.toBe('copied')
  })
})
