import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { dashboardUrl } from './dashboard-url'

describe('dashboardUrl', () => {
  beforeEach(() => {
    vi.stubGlobal('window', { location: { origin: 'https://shop.example.com' } })
  })

  afterEach(() => {
    vi.unstubAllGlobals()
    vi.unstubAllEnvs()
  })

  it('keeps the base path of a dashboard served under a sub-path', () => {
    vi.stubEnv('BASE_URL', '/dashboard/')

    expect(dashboardUrl('/reset-password')).toBe(
      'https://shop.example.com/dashboard/reset-password',
    )
    expect(dashboardUrl('/store_1/settings/imports')).toBe(
      'https://shop.example.com/dashboard/store_1/settings/imports',
    )
  })

  it('keeps a sub-path base written without the trailing slash', () => {
    vi.stubEnv('BASE_URL', '/dashboard')

    expect(dashboardUrl('/reset-password')).toBe(
      'https://shop.example.com/dashboard/reset-password',
    )
  })

  it('resolves against the origin for a dashboard served at the root', () => {
    vi.stubEnv('BASE_URL', '/')

    expect(dashboardUrl('/reset-password')).toBe('https://shop.example.com/reset-password')
  })
})
