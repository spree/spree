import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { Command } from 'commander'
import { afterEach, beforeEach, describe, expect, it, type Mock, vi } from 'vitest'
import { registerEjectCommand } from '../src/commands/eject'
import { dockerCompose, prepareDatabase } from '../src/docker'
import { CarryOverError, carryOverDatabase } from '../src/lib/carry-over-database'

const COMPOSE_DEV_STALE = `x-app: &app
  build:
    context: ./backend
    dockerfile: Dockerfile
  volumes:
    - .:/rails
    - bundle_cache:/usr/local/bundle

services:
  web:
    <<: *app
    command: ["bin/rails", "server", "-b", "0.0.0.0", "-p", "3000"]
  postgres:
    image: postgres:18-alpine
    healthcheck:
      test: pg_isready -U postgres
volumes:
  bundle_cache:
`

const COMPOSE_DEV_FIXED = COMPOSE_DEV_STALE.replace('- .:/rails', '- ./backend:/rails').replace(
  'pg_isready -U postgres',
  'pg_isready -h 127.0.0.1 -U postgres',
)

let projectDir: string

vi.mock('../src/context', () => ({
  detectProject: () => ({ mode: 'project', projectDir, port: 3000 }),
  findApiDir: (dir: string) =>
    ['server', 'backend'].find((name) => fs.existsSync(path.join(dir, name))) ?? 'server',
}))

vi.mock('../src/docker', () => ({
  dockerCompose: vi.fn().mockResolvedValue(undefined),
  prepareDatabase: vi.fn().mockResolvedValue(undefined),
}))

vi.mock('../src/lib/carry-over-database', () => ({
  CarryOverError: class CarryOverError extends Error {},
  DEVELOPMENT_DATABASE: 'spree_development',
  carryOverDatabase: vi.fn().mockResolvedValue('copied'),
}))

function makeProject(devComposeContent: string, apiDir = 'server'): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-eject-test-'))
  fs.mkdirSync(path.join(dir, apiDir))
  fs.writeFileSync(path.join(dir, 'docker-compose.yml'), 'services: {} # prebuilt-image compose\n')
  fs.writeFileSync(path.join(dir, 'docker-compose.dev.yml'), devComposeContent)
  return dir
}

async function runEject(...flags: string[]): Promise<void> {
  const program = new Command()
  registerEjectCommand(program)
  await program.parseAsync(['eject', ...flags], { from: 'user' })
}

describe('spree eject', () => {
  beforeEach(() => {
    vi.clearAllMocks()
  })

  afterEach(() => {
    if (projectDir) {
      fs.rmSync(projectDir, { recursive: true, force: true })
      projectDir = ''
    }
  })

  it('repairs a stale .:/rails bind-mount in both compose files', async () => {
    projectDir = makeProject(COMPOSE_DEV_STALE)

    await runEject()

    const active = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    const dev = fs.readFileSync(path.join(projectDir, 'docker-compose.dev.yml'), 'utf-8')
    expect(active).toContain('- ./server:/rails')
    expect(active).not.toContain('- .:/rails')
    expect(dev).toContain('- ./server:/rails')
    expect(dev).not.toContain('- .:/rails')
    // Named volumes are left untouched
    expect(active).toContain('- bundle_cache:/usr/local/bundle')
  })

  it('repairs the bind-mount against a legacy backend/ layout', async () => {
    projectDir = makeProject(COMPOSE_DEV_STALE, 'backend')

    await runEject()

    const active = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    expect(active).toContain('- ./backend:/rails')
    expect(active).not.toContain('- .:/rails')
  })

  it('copies an already-correct dev compose verbatim', async () => {
    projectDir = makeProject(COMPOSE_DEV_FIXED)

    await runEject()

    const active = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    const dev = fs.readFileSync(path.join(projectDir, 'docker-compose.dev.yml'), 'utf-8')
    expect(active).toBe(COMPOSE_DEV_FIXED)
    expect(dev).toBe(COMPOSE_DEV_FIXED)
    expect(fs.existsSync(path.join(projectDir, 'docker-compose.yml.tmp'))).toBe(false)
  })

  it('switches the postgres healthcheck to TCP in both compose files', async () => {
    projectDir = makeProject(COMPOSE_DEV_STALE)

    await runEject()

    for (const file of ['docker-compose.yml', 'docker-compose.dev.yml']) {
      const content = fs.readFileSync(path.join(projectDir, file), 'utf-8')
      expect(content).toContain('test: pg_isready -h 127.0.0.1 -U postgres')
    }
  })

  it('prepares the development database before starting the app server', async () => {
    projectDir = makeProject(COMPOSE_DEV_STALE)

    await runEject()

    expect(prepareDatabase).toHaveBeenCalledWith(projectDir, {
      stdio: 'inherit',
      composeFile: 'docker-compose.dev.yml',
    })
    expect(dockerCompose).toHaveBeenCalledWith(
      ['-f', 'docker-compose.dev.yml', 'up', '-d'],
      projectDir,
      { stdio: 'inherit' },
    )
    // Puma exits when spree_development is missing, so the database must
    // exist before `up -d` starts it.
    expect((prepareDatabase as Mock).mock.invocationCallOrder[0]).toBeLessThan(
      (dockerCompose as Mock).mock.invocationCallOrder[0],
    )
  })

  // The copy has to exist before the app's own database step runs, or that
  // step would create an empty database in its place.
  it('copies the current data before preparing the development database', async () => {
    projectDir = makeProject(COMPOSE_DEV_FIXED)

    await runEject()

    expect(carryOverDatabase).toHaveBeenCalledWith(projectDir, {
      apiPath: path.join(projectDir, 'server'),
      composeFile: 'docker-compose.dev.yml',
      fresh: false,
    })
    expect(vi.mocked(carryOverDatabase).mock.invocationCallOrder[0]).toBeLessThan(
      (prepareDatabase as Mock).mock.invocationCallOrder[0],
    )
  })

  it('passes --fresh through, to start with an empty database', async () => {
    projectDir = makeProject(COMPOSE_DEV_FIXED)

    await runEject('--fresh')

    expect(carryOverDatabase).toHaveBeenCalledWith(
      projectDir,
      expect.objectContaining({ fresh: true }),
    )
  })

  it.each([
    ['copied', 'a copy of the data'],
    ['kept', 'that was already here'],
    ['new', 'just created and'],
  ] as const)('says what happened to the data when it was %s', async (result, text) => {
    projectDir = makeProject(COMPOSE_DEV_FIXED)
    vi.mocked(carryOverDatabase).mockResolvedValueOnce(result)
    const written: string[] = []
    const write = vi.spyOn(process.stdout, 'write').mockImplementation((chunk) => {
      written.push(String(chunk))
      return true
    })
    const log = vi.spyOn(console, 'log').mockImplementation((...parts) => {
      written.push(parts.join(' '))
    })

    await runEject()

    write.mockRestore()
    log.mockRestore()
    expect(written.join('\n')).toContain(text)
  })

  // The data and the code would be out of step, so nothing is changed and the
  // message names the way forward.
  it('stops and keeps the prebuilt compose when the data cannot be copied', async () => {
    projectDir = makeProject(COMPOSE_DEV_FIXED)
    vi.mocked(carryOverDatabase).mockRejectedValueOnce(
      new CarryOverError('Run spree eject --fresh to eject with a new database.'),
    )
    const exit = vi.spyOn(process, 'exit').mockImplementation(((code?: number) => {
      throw new Error(`process.exit(${code})`)
    }) as never)
    const errors = vi.spyOn(console, 'error').mockImplementation(() => {})

    await expect(runEject()).rejects.toThrow('process.exit(1)')

    expect(errors.mock.calls.flat().join('\n')).toContain('spree eject --fresh')
    expect(prepareDatabase).not.toHaveBeenCalled()
    const active = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    expect(active).toBe('services: {} # prebuilt-image compose\n')
    exit.mockRestore()
    errors.mockRestore()
  })

  // docker-compose.yml is what marks a project ejected, so an eject that
  // stops part-way must leave it alone for the next command to eject again.
  it.each([
    [
      'preparing the database',
      () => vi.mocked(prepareDatabase).mockRejectedValueOnce(new Error('boom')),
    ],
    ['starting the stack', () => vi.mocked(dockerCompose).mockRejectedValueOnce(new Error('boom'))],
  ])('keeps the prebuilt compose when %s fails', async (_step, fail) => {
    projectDir = makeProject(COMPOSE_DEV_FIXED)
    fail()

    await expect(runEject()).rejects.toThrow('boom')

    const active = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    expect(active).toBe('services: {} # prebuilt-image compose\n')
  })
})
