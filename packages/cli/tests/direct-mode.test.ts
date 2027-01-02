import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { Command } from 'commander'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('execa', () => ({ execa: vi.fn().mockResolvedValue({ stdout: '' }) }))

vi.mock('../src/docker', () => ({
  dockerComposeExecOrRun: vi.fn().mockResolvedValue(undefined),
  dockerComposeCapture: vi.fn().mockResolvedValue(''),
  dockerComposeStream: vi.fn().mockResolvedValue(undefined),
  streamCommand: vi.fn().mockResolvedValue(undefined),
}))

vi.mock('@clack/prompts', () => ({
  log: { step: vi.fn(), info: vi.fn(), warn: vi.fn(), success: vi.fn() },
  note: vi.fn(),
  spinner: () => ({ start: vi.fn(), stop: vi.fn() }),
  confirm: vi.fn(),
  isCancel: () => false,
  cancel: vi.fn(),
}))

import { execa } from 'execa'
import { registerConsoleCommand } from '../src/commands/console'
import { registerDevCommand } from '../src/commands/dev'
import { registerExecCommand } from '../src/commands/exec'
import { registerGenerateCommand } from '../src/commands/generate'
import { registerMigrateCommand } from '../src/commands/migrate'
import { registerSeedCommand } from '../src/commands/seed'
import { registerTaskCommand } from '../src/commands/task'
import { registerUpgradeCommand } from '../src/commands/upgrade'
import { registerUserCommand } from '../src/commands/user'
import { detectProject } from '../src/context'
import {
  dockerComposeCapture,
  dockerComposeExecOrRun,
  dockerComposeStream,
  streamCommand,
} from '../src/docker'
import { DIRECT_COMMANDS, refuseOutsideDirectCommands } from '../src/runner'

let appDir: string
let cwd: ReturnType<typeof vi.spyOn>

function program(): Command {
  const root = new Command().enablePositionalOptions().exitOverride()
  refuseOutsideDirectCommands(root)
  for (const register of [
    registerMigrateCommand,
    registerTaskCommand,
    registerUpgradeCommand,
    registerConsoleCommand,
    registerSeedCommand,
    registerExecCommand,
    registerGenerateCommand,
    registerDevCommand,
    registerUserCommand,
  ]) {
    register(root)
  }
  return root
}

async function run(argv: string[]): Promise<void> {
  await program().parseAsync(argv, { from: 'user' })
}

function ranHere(file: string, args: string[], env?: Record<string, string>): void {
  expect(execa).toHaveBeenCalledWith(file, args, { cwd: appDir, env, stdio: 'inherit' })
}

beforeEach(() => {
  vi.clearAllMocks()
  // An image's app directory: no docker-compose.yml anywhere.
  appDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-direct-'))
  cwd = vi.spyOn(process, 'cwd').mockReturnValue(appDir)
  vi.spyOn(console, 'log').mockImplementation(() => {})
  vi.stubEnv('SPREE_CLI_RUNNER', 'direct')
})

afterEach(() => {
  vi.unstubAllEnvs()
  vi.restoreAllMocks()
  fs.rmSync(appDir, { recursive: true, force: true })
})

describe('detectProject', () => {
  it('uses the working directory without a compose file in direct mode', () => {
    expect(detectProject()).toEqual({ mode: 'direct', projectDir: appDir, port: 3000 })
  })

  it('still needs a compose file when the variable is anything else', () => {
    vi.stubEnv('SPREE_CLI_RUNNER', 'docker')
    expect(() => detectProject()).toThrow(/No docker-compose.yml found/)
  })
})

describe('direct mode', () => {
  it('lists the eight operations commands', () => {
    expect(DIRECT_COMMANDS).toEqual([
      'migrate',
      'migrate:status',
      'migrate:rollback',
      'task',
      'upgrade',
      'console',
      'seed',
      'exec',
    ])
  })

  it('applies migrations without copying any from the gems', async () => {
    await run(['migrate'])
    ranHere('bin/rails', ['db:migrate'])
    expect(dockerComposeExecOrRun).not.toHaveBeenCalled()
  })

  it('shows the migration status and rolls back here', async () => {
    await run(['migrate:status'])
    ranHere('bin/rails', ['db:migrate:status'])

    await run(['migrate:rollback', '--steps', '2'])
    ranHere('bin/rails', ['db:rollback', 'STEP=2'])
  })

  it('runs a task, the console, the seeds and a raw command here', async () => {
    await run(['task', 'search:reindex'])
    ranHere('bin/rails', ['spree:search:reindex'])

    await run(['console'])
    ranHere('bin/rails', ['console'])

    await run(['exec', 'ls', '-la'])
    ranHere('ls', ['-la'])

    await run(['seed'])
    expect(execa).toHaveBeenCalledWith('bin/rails', ['db:seed'], { cwd: appDir })
    expect(dockerComposeCapture).not.toHaveBeenCalled()
  })

  it('leaves Ctrl+C to the command while it runs', async () => {
    const before = process.listenerCount('SIGINT')
    let during = 0
    vi.mocked(execa).mockImplementationOnce((async () => {
      during = process.listenerCount('SIGINT')
      return { stdout: '' }
    }) as never)

    await run(['console'])

    expect(during).toBe(before + 1)
    expect(process.listenerCount('SIGINT')).toBe(before)
  })

  it('runs only the post-deploy upgrade steps, with the same flags', async () => {
    await run(['upgrade'])
    expect(execa).toHaveBeenCalledTimes(1)
    ranHere('bin/rails', ['spree:upgrade'], {})

    vi.mocked(execa).mockClear()
    await run(['upgrade', '--plan', '--to', '6.1'])
    ranHere('bin/rails', ['spree:upgrade'], { DRY_RUN: '1', TO: '6.1' })

    vi.mocked(execa).mockClear()
    await run(['upgrade', '--step', 'channels'])
    ranHere('bin/rails', ['spree:upgrade'], { STEP: 'channels' })

    // The deprecated name still runs the same steps.
    vi.mocked(execa).mockClear()
    vi.spyOn(console, 'error').mockImplementation(() => {})
    await run(['update'])
    ranHere('bin/rails', ['spree:upgrade'], {})
  })

  it('says to run from the app directory when the command is not there', async () => {
    vi.mocked(execa).mockRejectedValueOnce(Object.assign(new Error('spawn'), { code: 'ENOENT' }))

    await expect(run(['migrate'])).rejects.toThrow(
      `bin/rails was not found in ${appDir}. Run spree from the app's directory.`,
    )
  })

  it('keeps the error of a missing command looked up on the path', async () => {
    const missing = Object.assign(new Error('spawn no-such-tool ENOENT'), { code: 'ENOENT' })
    vi.mocked(execa).mockRejectedValueOnce(missing)

    await expect(run(['exec', 'no-such-tool'])).rejects.toBe(missing)
  })

  it.each([undefined, '', 'development', 'test'])(
    'runs a generator here when RAILS_ENV is %j',
    async (railsEnv) => {
      vi.stubEnv('RAILS_ENV', railsEnv)

      await run(['generate', 'model', 'Brand'])

      expect(streamCommand).toHaveBeenCalledWith(
        'bin/rails',
        ['generate', 'spree:model', 'Brand'],
        appDir,
        expect.any(Function),
      )
      expect(dockerComposeStream).not.toHaveBeenCalled()
    },
  )

  it("shows a generator's full output with --verbose", async () => {
    vi.stubEnv('RAILS_ENV', undefined)
    await run(['generate', '--verbose', 'migration', 'AddFoo'])
    ranHere('bin/rails', ['generate', 'migration', 'AddFoo'])
  })

  it.each(['production', 'staging'])('refuses a generator when RAILS_ENV is %s', async (env) => {
    vi.stubEnv('RAILS_ENV', env)
    const error = vi.spyOn(console, 'error').mockImplementation(() => {})
    vi.spyOn(process, 'exit').mockImplementation((() => {
      throw new Error('exit')
    }) as never)

    await expect(run(['g', 'model', 'Brand'])).rejects.toThrow('exit')

    expect(error.mock.calls[0][0]).toContain("spree generate needs the project's source.")
    expect(streamCommand).not.toHaveBeenCalled()
  })

  it.each([['dev'], ['user', 'create']])(
    'stops `spree %s` with one line naming the developer machine',
    async (...argv) => {
      const error = vi.spyOn(console, 'error').mockImplementation(() => {})
      const exit = vi.spyOn(process, 'exit').mockImplementation((() => {
        throw new Error('exit')
      }) as never)

      await expect(run(argv)).rejects.toThrow('exit')

      expect(exit).toHaveBeenCalledWith(1)
      expect(error).toHaveBeenCalledTimes(1)
      expect(error.mock.calls[0][0]).toContain(
        `spree ${argv[0]} needs the project's source. Run it on your machine.`,
      )
      expect(execa).not.toHaveBeenCalled()
    },
  )
})

describe('docker mode', () => {
  beforeEach(() => {
    vi.unstubAllEnvs()
    fs.writeFileSync(path.join(appDir, 'docker-compose.yml'), 'services: {}\n')
  })

  it('runs the same commands through Docker Compose', async () => {
    await run(['migrate'])
    expect(dockerComposeExecOrRun).toHaveBeenCalledWith(
      ['bin/rails', 'spree:install:migrations', 'db:migrate'],
      appDir,
      { edgeHint: expect.any(String) },
    )

    await run(['task', 'search:reindex'])
    expect(dockerComposeExecOrRun).toHaveBeenCalledWith(
      ['bin/rails', 'spree:search:reindex'],
      appDir,
      {},
    )

    await run(['seed'])
    expect(dockerComposeCapture).toHaveBeenCalledWith(['bin/rails', 'db:seed'], appDir)
    expect(execa).not.toHaveBeenCalled()
    expect(cwd).toHaveBeenCalled()
  })
})
