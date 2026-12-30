import { beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('execa', () => ({ execa: vi.fn() }))

import { execa } from 'execa'
import { PNPM_VERSION } from '../src/constants'
import { scaffoldApp } from '../src/dashboard'
import { usePnpmViaNpx } from '../src/utils'

describe('scaffoldApp', () => {
  beforeEach(() => vi.mocked(execa).mockClear())

  it('runs `spree add <app>` through the project-local CLI, quietly', async () => {
    await scaffoldApp('/tmp/project', 'seller-dashboard', { install: true, packageManager: 'npm' })

    // npm reaches the local CLI through npx; --quiet suppresses the command's
    // own summary because the scaffold prints its own.
    expect(vi.mocked(execa)).toHaveBeenCalledWith(
      'npx',
      ['spree', 'add', 'seller-dashboard', '--quiet'],
      expect.objectContaining({ cwd: '/tmp/project' }),
    )
  })

  it('passes --no-install through when installing is skipped', async () => {
    await scaffoldApp('/tmp/project', 'dashboard', { install: false, packageManager: 'pnpm' })

    expect(vi.mocked(execa).mock.calls[0][1]).toContain('--no-install')
  })

  it('runs the CLI through the pinned pnpm from npx when pnpm is not installed', async () => {
    usePnpmViaNpx()
    try {
      await scaffoldApp('/tmp/project', 'dashboard', { install: true, packageManager: 'pnpm' })
    } finally {
      usePnpmViaNpx(false)
    }

    expect(vi.mocked(execa)).toHaveBeenCalledWith(
      'npx',
      ['-y', `pnpm@${PNPM_VERSION}`, 'spree', 'add', 'dashboard', '--quiet'],
      expect.objectContaining({ cwd: '/tmp/project' }),
    )
  })
})
