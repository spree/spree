import os from 'node:os'
import path from 'node:path'
import { execa } from 'execa'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { PNPM_VERSION } from '../src/constants'
import {
  cdTarget,
  detectPackageManager,
  generateEncryptionKeys,
  generateSecretKeyBase,
  installCommand,
  isPnpmAvailable,
  localCommand,
  localInstallCommand,
  localRunCommand,
  runCommand,
  storefrontPm,
  toExeca,
  usePnpmViaNpx,
} from '../src/utils'

vi.mock('execa', async (importOriginal) => ({
  ...(await importOriginal<typeof import('execa')>()),
  execa: vi.fn(),
}))

describe('detectPackageManager', () => {
  const originalEnv = process.env.npm_config_user_agent

  beforeEach(() => {
    process.env.npm_config_user_agent = originalEnv
    vi.mocked(execa).mockReset()
  })

  it('respects an explicit yarn agent', async () => {
    process.env.npm_config_user_agent = 'yarn/1.22.0 npm/? node/v20.0.0'
    await expect(detectPackageManager()).resolves.toBe('yarn')
  })

  it('respects an explicit pnpm agent', async () => {
    process.env.npm_config_user_agent = 'pnpm/8.0.0 npm/? node/v20.0.0'
    await expect(detectPackageManager()).resolves.toBe('pnpm')
  })

  // An npm agent is the default runner (`npx create-spree-app`), not a
  // choice — the project gets pnpm, installed or not (see isPnpmAvailable).
  it('picks pnpm over an npm agent', async () => {
    process.env.npm_config_user_agent = 'npm/10.0.0 node/v20.0.0'
    await expect(detectPackageManager()).resolves.toBe('pnpm')
  })

  it('picks pnpm when the agent is unknown', async () => {
    delete process.env.npm_config_user_agent
    await expect(detectPackageManager()).resolves.toBe('pnpm')
  })
})

describe('isPnpmAvailable', () => {
  const originalEnv = process.env.npm_config_user_agent

  beforeEach(() => {
    process.env.npm_config_user_agent = originalEnv
    vi.mocked(execa).mockReset()
  })

  it('trusts a pnpm agent without spawning anything', async () => {
    process.env.npm_config_user_agent = 'pnpm/12.26.0 npm/? node/v26.0.0'
    await expect(isPnpmAvailable()).resolves.toBe(true)
    expect(execa).not.toHaveBeenCalled()
  })

  it('asks `pnpm --version` under any other agent', async () => {
    process.env.npm_config_user_agent = 'npm/10.0.0 node/v20.0.0'
    await expect(isPnpmAvailable()).resolves.toBe(true)
    // From the user's home with version switching off, so no package.json
    // pin can refuse the probe or swap in another pnpm.
    expect(execa).toHaveBeenCalledWith('pnpm', ['--version'], {
      stdio: 'ignore',
      cwd: os.homedir(),
      env: {
        pnpm_config_pm_on_fail: 'ignore',
        npm_config_manage_package_manager_versions: 'false',
      },
    })
  })

  it('reports false when pnpm is not installed', async () => {
    process.env.npm_config_user_agent = 'npm/10.0.0 node/v20.0.0'
    vi.mocked(execa).mockRejectedValue(new Error('spawn pnpm ENOENT'))
    await expect(isPnpmAvailable()).resolves.toBe(false)
  })
})

describe('pnpm through npx', () => {
  afterEach(() => usePnpmViaNpx(false))

  it('uses the installed pnpm by default', () => {
    expect(localCommand('pnpm')).toBe('pnpm')
    expect(localRunCommand('pnpm')).toBe('pnpm')
    expect(localInstallCommand('pnpm')).toBe('pnpm install')
  })

  it('runs the pinned pnpm through npx when pnpm is not installed', () => {
    usePnpmViaNpx()
    expect(localCommand('pnpm')).toBe(`npx pnpm@${PNPM_VERSION}`)
    expect(localRunCommand('pnpm')).toBe(`npx pnpm@${PNPM_VERSION}`)
    expect(localInstallCommand('pnpm')).toBe(`npx pnpm@${PNPM_VERSION} install`)
  })

  it('leaves npm and yarn alone', () => {
    usePnpmViaNpx()
    expect(localRunCommand('npm')).toBe('npx')
    expect(localInstallCommand('npm')).toBe('npm install')
    expect(localInstallCommand('yarn')).toBe('yarn')
  })

  it('answers npx install prompts only for the pnpm fallback', () => {
    expect(toExeca(`npx pnpm@${PNPM_VERSION} install`, ['--frozen-lockfile'])).toEqual([
      'npx',
      ['-y', `pnpm@${PNPM_VERSION}`, 'install', '--frozen-lockfile'],
    ])
    // `npx spree` runs the local bin; -y would let it fetch a package named spree.
    expect(toExeca('npx', ['spree', 'dev'])).toEqual(['npx', ['spree', 'dev']])
    expect(toExeca('pnpm install')).toEqual(['pnpm', ['install']])
  })
})

describe('generateSecretKeyBase', () => {
  it('returns a 128-character hex string', () => {
    const key = generateSecretKeyBase()
    expect(key).toMatch(/^[0-9a-f]{128}$/)
  })

  it('generates unique values', () => {
    const key1 = generateSecretKeyBase()
    const key2 = generateSecretKeyBase()
    expect(key1).not.toBe(key2)
  })
})

describe('generateEncryptionKeys', () => {
  it('returns 32-character alphanumeric values like db:encryption:init', () => {
    const keys = generateEncryptionKeys()
    for (const value of Object.values(keys)) {
      expect(value).toMatch(/^[A-Za-z0-9]{32}$/)
    }
  })

  it('generates distinct values', () => {
    const keys = generateEncryptionKeys()
    expect(new Set(Object.values(keys)).size).toBe(3)
    expect(generateEncryptionKeys().primaryKey).not.toBe(keys.primaryKey)
  })
})

describe('installCommand', () => {
  it('returns "npm install" for npm', () => {
    expect(installCommand('npm')).toBe('npm install')
  })

  it('returns "yarn" for yarn', () => {
    expect(installCommand('yarn')).toBe('yarn')
  })

  it('returns "pnpm install" for pnpm', () => {
    expect(installCommand('pnpm')).toBe('pnpm install')
  })
})

describe('runCommand', () => {
  it('returns "npx" for npm', () => {
    expect(runCommand('npm')).toBe('npx')
  })

  it('returns "yarn" for yarn', () => {
    expect(runCommand('yarn')).toBe('yarn')
  })

  it('returns "pnpm" for pnpm', () => {
    expect(runCommand('pnpm')).toBe('pnpm')
  })
})

describe('storefrontPm', () => {
  it('maps yarn to pnpm — corepack-managed yarn refuses the pnpm-pinned storefront', () => {
    expect(storefrontPm('yarn')).toBe('pnpm')
  })

  it('keeps npm and pnpm as-is', () => {
    expect(storefrontPm('npm')).toBe('npm')
    expect(storefrontPm('pnpm')).toBe('pnpm')
  })
})

describe('cdTarget', () => {
  const windows = process.platform === 'win32'
  const home = path.resolve('/home/me')

  it('keeps the path the user typed, relative to where they ran the command', () => {
    expect(cdTarget(path.join(home, 'my-store'), home)).toBe('my-store')
    expect(cdTarget(path.join(home, 'projects', 'my-store'), home)).toBe(
      path.join('projects', 'my-store'),
    )
    expect(cdTarget(path.resolve('/srv/my-store'), home)).toBe(
      path.join('..', '..', 'srv', 'my-store'),
    )
  })

  it('quotes characters PowerShell would split on, on Windows only', () => {
    expect(cdTarget(path.join(home, 'shop,us'), home)).toBe(windows ? '"shop,us"' : 'shop,us')
  })

  it('quotes paths the shell would split or expand', () => {
    expect(cdTarget(path.join(home, "my store's"), home)).toBe(
      windows ? `"my store's"` : `'my store'\\''s'`,
    )
  })
})
