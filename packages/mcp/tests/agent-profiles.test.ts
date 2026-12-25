import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import {
  callerKey,
  createAgentProfiles,
  MAX_ADDRESSES_PER_CALLER,
  MAX_OPEN_FETCHES,
} from '../src/store/agent-profiles'
import type { FetchResult } from '../src/store/guarded-fetch'
import { guardedFetch } from '../src/store/guarded-fetch'
import { AGENT_IP } from './support'

vi.mock('../src/store/guarded-fetch', () => ({ guardedFetch: vi.fn() }))
const fetched = vi.mocked(guardedFetch)

const URL_1 = 'https://agent.example/profile'
const answer = (body: unknown, status = 200): FetchResult => ({
  ok: true,
  status,
  body: typeof body === 'string' ? body : JSON.stringify(body),
})

beforeEach(() => {
  vi.useFakeTimers({ now: new Date('2026-12-24T12:00:00Z') })
  fetched.mockReset().mockResolvedValue(answer({ keys: [] }))
})
afterEach(() => {
  vi.useRealTimers()
})

describe('read', () => {
  it('keeps a profile, and shares one fetch between calls at the same moment', async () => {
    const profiles = createAgentProfiles()
    const [first, second] = await Promise.all([
      profiles.read(URL_1, AGENT_IP),
      profiles.read(`${URL_1}#fragment`, '198.51.100.9'),
    ])

    expect(first).toEqual({ keys: [] })
    expect(second).toBe(first)
    expect(fetched).toHaveBeenCalledTimes(1)
    expect(fetched).toHaveBeenCalledWith(URL_1, { maxBytes: 131_072, timeoutMs: 5_000 })

    vi.advanceTimersByTime(60_000)
    await profiles.read(URL_1, AGENT_IP)
    expect(fetched).toHaveBeenCalledTimes(2)
  })

  it.each<[string, FetchResult]>([
    ['a failed fetch', { ok: false, error: 'timeout' }],
    ['an error status', answer({ keys: [] }, 500)],
    ['a body that is not JSON', answer('<html>')],
    ['a body that is not an object', answer([])],
  ])('answers null for %s, and asks again only after a short time', async (_name, result) => {
    fetched.mockResolvedValue(result)
    const profiles = createAgentProfiles()

    expect(await profiles.read(URL_1, AGENT_IP)).toBeNull()
    expect(await profiles.read(URL_1, AGENT_IP)).toBeNull()
    expect(fetched).toHaveBeenCalledTimes(1)

    vi.advanceTimersByTime(30_000)
    await profiles.read(URL_1, AGENT_IP)
    expect(fetched).toHaveBeenCalledTimes(2)
  })

  it('limits how many addresses one caller makes it fetch in a minute', async () => {
    const profiles = createAgentProfiles()
    for (let index = 0; index < MAX_ADDRESSES_PER_CALLER; index += 1) {
      expect(await profiles.read(`${URL_1}?${index}`, AGENT_IP)).not.toBeNull()
    }

    expect(await profiles.read(`${URL_1}?more`, AGENT_IP)).toBeNull()
    expect(fetched).toHaveBeenCalledTimes(MAX_ADDRESSES_PER_CALLER)
    // A kept profile costs no fetch, and another caller has a limit of its own.
    expect(await profiles.read(`${URL_1}?0`, AGENT_IP)).not.toBeNull()
    expect(await profiles.read(`${URL_1}?more`, '198.51.100.9')).not.toBeNull()

    vi.advanceTimersByTime(60_000)
    expect(await profiles.read(`${URL_1}?later`, AGENT_IP)).not.toBeNull()
  })
})

describe('all callers together', () => {
  it('have a limit on fetches open at once', async () => {
    const finish: Array<(result: FetchResult) => void> = []
    fetched.mockImplementation(() => new Promise((resolve) => finish.push(resolve)))
    const profiles = createAgentProfiles()
    const open = Array.from({ length: MAX_OPEN_FETCHES }, (_, index) =>
      profiles.read(`${URL_1}?${index}`, `198.51.100.${index}`),
    )

    expect(await profiles.read(`${URL_1}?more`, AGENT_IP)).toBeNull()
    expect(fetched).toHaveBeenCalledTimes(MAX_OPEN_FETCHES)

    for (const done of finish) done(answer({ keys: [] }))
    await Promise.all(open)
    fetched.mockResolvedValue(answer({ keys: [] }))
    expect(await profiles.read(`${URL_1}?more`, AGENT_IP)).toEqual({ keys: [] })
  })
})

describe('refresh', () => {
  it('fetches a kept profile again, once a minute for one origin', async () => {
    const profiles = createAgentProfiles()
    await profiles.read(URL_1, AGENT_IP)
    vi.advanceTimersByTime(1)
    fetched.mockResolvedValue(answer({ keys: ['new'] }))

    expect(await profiles.refresh(URL_1, AGENT_IP, Date.now())).toEqual({ keys: ['new'] })
    expect(await profiles.read(URL_1, AGENT_IP)).toEqual({ keys: ['new'] })
    vi.advanceTimersByTime(1)
    expect(await profiles.refresh(URL_1, AGENT_IP, Date.now())).toBeNull()
    expect(await profiles.refresh('https://agent.example/other', AGENT_IP, Date.now())).toBeNull()

    vi.advanceTimersByTime(60_000)
    expect(await profiles.refresh(URL_1, AGENT_IP, Date.now())).not.toBeNull()
  })

  it('does not fetch again a profile this very call fetched', async () => {
    const profiles = createAgentProfiles()
    const since = Date.now()
    await profiles.read(URL_1, AGENT_IP)

    expect(await profiles.refresh(URL_1, AGENT_IP, since)).toEqual({ keys: [] })
    expect(fetched).toHaveBeenCalledTimes(1)
  })

  it('gives calls at the same moment the one profile fetched again', async () => {
    const profiles = createAgentProfiles()
    await profiles.read(URL_1, AGENT_IP)
    vi.advanceTimersByTime(1)
    fetched.mockResolvedValue(answer({ keys: ['new'] }))
    const call = async () => {
      const since = Date.now()
      await profiles.read(URL_1, AGENT_IP)
      return profiles.refresh(URL_1, AGENT_IP, since)
    }

    expect(await Promise.all([call(), call()])).toEqual([{ keys: ['new'] }, { keys: ['new'] }])
    expect(fetched).toHaveBeenCalledTimes(2)
  })

  it('gives a call that reads during a failing refresh the kept profile', async () => {
    const profiles = createAgentProfiles()
    await profiles.read(URL_1, AGENT_IP)
    vi.advanceTimersByTime(1)
    fetched.mockResolvedValue({ ok: false, error: 'timeout' })

    const refresh = profiles.refresh(URL_1, AGENT_IP, Date.now())
    expect(await profiles.read(URL_1, AGENT_IP)).toEqual({ keys: [] })
    expect(await refresh).toBeNull()
  })

  it('leaves the kept profile in place when the fetch fails', async () => {
    const profiles = createAgentProfiles()
    await profiles.read(URL_1, AGENT_IP)
    vi.advanceTimersByTime(1)
    fetched.mockResolvedValue({ ok: false, error: 'timeout' })

    expect(await profiles.refresh(URL_1, AGENT_IP, Date.now())).toBeNull()
    expect(await profiles.read(URL_1, AGENT_IP)).toEqual({ keys: [] })
  })
})

describe('callerKey', () => {
  it('counts an IPv6 /64 as one caller, and a mapped IPv4 address as itself', () => {
    expect(callerKey('203.0.113.7')).toBe('203.0.113.7')
    expect(callerKey('::ffff:203.0.113.7')).toBe('203.0.113.7')
    expect(callerKey('::ffff:cb00:7107')).toBe('203.0.113.7')
    expect(callerKey('0:0:0:0:0:FFFF:cb00:7107')).toBe('203.0.113.7')
    expect(callerKey('2001:DB8:0:1::5')).toBe('2001:db8:0:1')
    expect(callerKey('2001:db8:0:1:aaaa:bbbb:cccc:dddd')).toBe('2001:db8:0:1')
    expect(callerKey('2001:db8:0:2::5')).toBe('2001:db8:0:2')
    expect(callerKey('2001:db8::')).toBe('2001:db8:0:0')
    expect(callerKey('fe80::1%en0')).toBe('fe80:0:0:0')
  })
})
