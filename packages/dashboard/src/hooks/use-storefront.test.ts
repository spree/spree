import type { Storefront } from '@spree/admin-sdk'
import { QueryClient } from '@tanstack/react-query'
import { beforeEach, describe, expect, it } from 'vitest'
import { cacheStorefrontAnswer } from './use-storefront'

const keys = { queryKey: ['store_1', 'storefront'], keyKey: ['store_1', 'storefront-key'] }

function answer(attributes: Partial<Storefront>) {
  return { status: 'checking', key_id: 'a', secret_key: null, ...attributes } as Storefront
}

/** Starts a request whose answer arrives when `respond` is called. */
function start(queryClient: QueryClient) {
  let respond!: (storefront: Storefront) => void
  const response = new Promise<Storefront>((resolve) => {
    respond = resolve
  })
  const done = cacheStorefrontAnswer(queryClient, keys, () => response)
  return (storefront: Storefront) => {
    respond(storefront)
    return done
  }
}

describe('cacheStorefrontAnswer', () => {
  let queryClient: QueryClient

  beforeEach(() => {
    queryClient = new QueryClient()
    queryClient.setQueryData(keys.queryKey, answer({ key_id: 'a' }))
  })

  it('keeps a renewed key for the session', async () => {
    const renewed = answer({ key_id: 'b', secret_key: 'secret' })
    await start(queryClient)(renewed)

    expect(queryClient.getQueryData(keys.queryKey)).toEqual(renewed)
    expect(queryClient.getQueryData(keys.keyKey)).toEqual({ id: 'b', value: 'secret' })
  })

  it('drops an answer that arrives after signing out', async () => {
    const respond = start(queryClient)
    queryClient.clear()
    // The next person opens the same store before the answer arrives.
    queryClient.setQueryData(keys.keyKey, null)
    await respond(answer({ key_id: 'b', secret_key: 'secret' }))

    expect(queryClient.getQueryData(keys.keyKey)).toBeNull()
    expect(queryClient.getQueryData(keys.queryKey)).toBeUndefined()
  })

  it('never shows an older answer over a renewed key', async () => {
    const saveSettings = start(queryClient)
    const renewed = answer({ key_id: 'b', secret_key: 'secret' })
    await start(queryClient)(renewed)
    await saveSettings(answer({ key_id: 'a' }))

    expect(queryClient.getQueryData(keys.queryKey)).toEqual(renewed)
    expect(queryClient.getQueryState(keys.queryKey)?.isInvalidated).toBe(true)
  })
})
