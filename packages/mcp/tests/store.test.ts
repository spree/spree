import { describe, expect, it } from 'vitest'
import { bindStore } from '../src/store/store'
import { page, stubApi } from './support'

describe('bindStore', () => {
  it("gives up on every call once the request's deadline has passed", async () => {
    const { client, calls } = stubApi({ 'GET /markets': page([]) })
    const deadline = new AbortController()
    const store = bindStore(client, {
      buyerIp: '203.0.113.7',
      timeoutMs: 15_000,
      deadline: deadline.signal,
      onRateLimited: () => {},
      onKeyRefused: () => {},
    })

    await expect(store.markets.list()).resolves.toBeDefined()
    deadline.abort()
    await expect(store.markets.list()).rejects.toThrow()
    expect(calls.at(-1)?.headers.get('x-spree-buyer-ip')).toBe('203.0.113.7')
  })
})
