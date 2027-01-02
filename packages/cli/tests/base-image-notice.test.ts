import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { newerBaseImageNotice } from '../src/lib/base-image-notice.js'

const LOCAL = 'sha256:aaa'
const NEWER = 'sha256:bbb'

describe('newerBaseImageNotice', () => {
  let dir: string
  let cacheFile: string

  const registry = (digest: string | null) =>
    vi.fn(async (url: string | URL | Request) =>
      String(url).includes('/token')
        ? new Response(JSON.stringify({ token: 't' }), { status: 200 })
        : new Response(null, {
            status: digest ? 200 : 404,
            headers: digest ? { 'docker-content-digest': digest } : {},
          }),
    ) as unknown as typeof fetch

  const compose = (image: string) =>
    fs.writeFileSync(path.join(dir, 'docker-compose.yml'), `x-app: &app\n  image: ${image}\n`)

  beforeEach(() => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-base-notice-'))
    cacheFile = path.join(dir, 'cache', 'check.json')
    compose('ghcr.io/spree/spree-base:6-build')
  })

  afterEach(() => fs.rmSync(dir, { recursive: true, force: true }))

  const notice = (fetchFn: typeof fetch, local: string[] = [LOCAL], now = 1_000_000) =>
    newerBaseImageNotice(dir, { fetch: fetchFn, cacheFile, now, localDigests: async () => local })

  it('says so when the registry has a newer build', async () => {
    expect(await notice(registry(NEWER))).toContain('Run `spree build` to pull it')
  })

  it('says nothing when the local image is the newest', async () => {
    expect(await notice(registry(LOCAL))).toBeUndefined()
  })

  it('asks the registry at most once a day, and keeps showing the notice until the pull', async () => {
    const fetchFn = registry(NEWER)
    await notice(fetchFn)
    const calls = vi.mocked(fetchFn).mock.calls.length

    expect(await notice(fetchFn, [LOCAL], 1_000_000 + 60_000)).toBeDefined()
    expect(vi.mocked(fetchFn).mock.calls.length).toBe(calls)

    expect(await notice(fetchFn, [NEWER], 1_000_000 + 60_000)).toBeUndefined()

    await notice(fetchFn, [LOCAL], 1_000_000 + 25 * 60 * 60 * 1000)
    expect(vi.mocked(fetchFn).mock.calls.length).toBeGreaterThan(calls)
  })

  it('checks the edge tag too', async () => {
    compose('ghcr.io/spree/spree-base:edge-build')
    expect(await notice(registry(NEWER))).toContain('spree-base:edge-build')
  })

  it('says nothing for a pinned tag, a project not on the base image, or an image not pulled yet', async () => {
    compose('ghcr.io/spree/spree-base:6-202611160323-build')
    expect(await notice(registry(NEWER))).toBeUndefined()

    compose('ghcr.io/spree/spree:latest')
    expect(await notice(registry(NEWER))).toBeUndefined()

    compose('ghcr.io/spree/spree-base:6-build')
    expect(await notice(registry(NEWER), [])).toBeUndefined()
  })

  it('says nothing when the registry cannot be reached', async () => {
    const failing = vi.fn(async () => {
      throw new Error('offline')
    }) as unknown as typeof fetch
    expect(await notice(failing)).toBeUndefined()
    expect(await notice(registry(null))).toBeUndefined()
  })
})
