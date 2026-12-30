import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import {
  forgetAuthorization,
  pendingAuthorization,
  rememberAuthorization,
} from './pending-authorization'

const search = { client_id: 'https://agent.example/client.json', state: 'xyz' }

describe('an authorization request kept during sign-in', () => {
  beforeEach(() => {
    const stored = new Map<string, string>()
    vi.stubGlobal('window', {
      sessionStorage: {
        getItem: (key: string) => stored.get(key) ?? null,
        setItem: (key: string, value: string) => stored.set(key, value),
        removeItem: (key: string) => stored.delete(key),
      },
    })
  })
  afterEach(() => vi.unstubAllGlobals())

  it('remembers one that names no store', () => {
    rememberAuthorization('/connect', search)
    expect(pendingAuthorization()).toEqual({ storeId: null, search })
  })

  it('remembers the store of one that names it', () => {
    rememberAuthorization('/store_1/oauth/authorize', search)
    expect(pendingAuthorization()).toEqual({ storeId: 'store_1', search })
  })

  it('ignores every other page', () => {
    rememberAuthorization('/store_1/orders', {})
    expect(pendingAuthorization()).toBeNull()
  })

  it('is dropped when another page is opened while signed out', () => {
    rememberAuthorization('/connect', search)
    rememberAuthorization('/store_1/orders', {})
    expect(pendingAuthorization()).toBeNull()
  })

  it('survives a return to the landing page', () => {
    rememberAuthorization('/connect', search)
    rememberAuthorization('/', {})
    expect(pendingAuthorization()).toEqual({ storeId: null, search })
  })

  it('is used once', () => {
    rememberAuthorization('/connect', search)
    forgetAuthorization()
    expect(pendingAuthorization()).toBeNull()
  })
})
