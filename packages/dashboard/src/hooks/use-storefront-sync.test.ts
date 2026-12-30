import type { WebhookDelivery, WebhookEndpoint } from '@spree/admin-sdk'
import { describe, expect, it } from 'vitest'
import {
  STOREFRONT_WEBHOOK_SUBSCRIPTIONS,
  storefrontSyncHealth,
  storefrontWebhookState,
  subscribedTo,
} from './use-storefront-sync'

const STOREFRONT = 'https://shop.example.com'
const WEBHOOK_URL = 'https://shop.example.com/api/webhooks/spree'

function endpoint(attributes: Partial<WebhookEndpoint>): WebhookEndpoint {
  return {
    id: 'whe_1',
    name: null,
    url: WEBHOOK_URL,
    active: true,
    subscriptions: STOREFRONT_WEBHOOK_SUBSCRIPTIONS,
    disabled_reason: null,
    created_at: '2026-12-01T00:00:00Z',
    updated_at: '2026-12-01T00:00:00Z',
    disabled_at: null,
    secret_key: null,
    last_delivery_at: null,
    recent_delivery_count: 0,
    recent_failure_count: 0,
    total_delivery_count: 0,
    successful_delivery_count: 0,
    failed_delivery_count: 0,
    ...attributes,
  }
}

describe('subscribedTo', () => {
  it('matches exact names and wildcards, and treats no subscriptions as every event', () => {
    expect(subscribedTo(['product.updated'], 'product.updated')).toBe(true)
    expect(subscribedTo(['product.*'], 'product.updated')).toBe(true)
    expect(subscribedTo(['*'], 'store.updated')).toBe(true)
    expect(subscribedTo([], 'store.updated')).toBe(true)
    expect(subscribedTo(['product.*'], 'product_collection.created')).toBe(false)
    expect(subscribedTo(['order.placed'], 'store.updated')).toBe(false)
  })
})

describe('storefrontWebhookState', () => {
  it('is not_configured without a storefront URL', () => {
    expect(storefrontWebhookState(null, [endpoint({})]).status).toBe('not_configured')
  })

  it('is not_connected when no endpoint delivers to the storefront', () => {
    const state = storefrontWebhookState(`${STOREFRONT}/`, [
      endpoint({ url: 'https://hooks.example.com/orders' }),
    ])

    expect(state).toMatchObject({
      status: 'not_connected',
      url: WEBHOOK_URL,
      endpoint: null,
      subscriptions: STOREFRONT_WEBHOOK_SUBSCRIPTIONS,
    })
  })

  it('is connected when the endpoint at the storefront URL receives every storefront event', () => {
    const current = endpoint({
      subscriptions: [
        'product.*',
        'collection.*',
        'product_collection.*',
        'category.*',
        'product_category.*',
        'seller.*',
        'store.*',
      ],
    })

    expect(storefrontWebhookState(STOREFRONT, [current])).toMatchObject({
      status: 'connected',
      endpoint: current,
    })
  })

  it('is incomplete when that endpoint misses some, and adds them to the events it has', () => {
    const state = storefrontWebhookState(STOREFRONT, [
      endpoint({ subscriptions: ['order.placed'] }),
    ])

    expect(state.status).toBe('incomplete')
    expect(state.subscriptions).toEqual(['order.placed', ...STOREFRONT_WEBHOOK_SUBSCRIPTIONS])
  })

  it('is outdated when the endpoint it connected delivers to an old storefront URL', () => {
    const older = endpoint({
      id: 'whe_older',
      name: 'Storefront',
      url: 'https://older.example.com/api/webhooks/spree',
      created_at: '2026-11-01T00:00:00Z',
    })
    const old = endpoint({
      id: 'whe_old',
      name: 'Storefront',
      url: 'https://old.example.com/api/webhooks/spree',
    })

    expect(storefrontWebhookState(STOREFRONT, [older, old])).toMatchObject({
      status: 'outdated',
      endpoint: old,
    })
  })

  it('leaves an endpoint added for another storefront alone', () => {
    const staging = endpoint({
      name: 'Staging',
      url: 'https://staging.example.com/api/webhooks/spree',
    })

    expect(storefrontWebhookState(STOREFRONT, [staging]).status).toBe('not_connected')
  })

  it('keeps an endpoint that receives every event doing so', () => {
    const state = storefrontWebhookState(STOREFRONT, [
      endpoint({
        name: 'Storefront',
        url: 'https://old.example.com/api/webhooks/spree',
        subscriptions: [],
      }),
    ])

    expect(state.subscriptions).toEqual([])
  })
})

describe('storefrontSyncHealth', () => {
  const connected = storefrontWebhookState(STOREFRONT, [endpoint({})])
  const answered = (attributes: Partial<WebhookDelivery>) =>
    ({ delivered_at: '2026-12-01T00:00:00Z', success: false, ...attributes }) as WebhookDelivery

  it('is off or needs an update until the endpoint at the storefront URL is complete', () => {
    expect(storefrontSyncHealth(storefrontWebhookState(null, []), null)).toBeNull()
    expect(storefrontSyncHealth(storefrontWebhookState(STOREFRONT, []), null)).toBe('off')
    const incomplete = storefrontWebhookState(STOREFRONT, [endpoint({ subscriptions: ['x.y'] })])
    expect(storefrontSyncHealth(incomplete, null)).toBe('needs_update')
  })

  it('is paused when the endpoint is disabled, and checking while a test is out', () => {
    const paused = storefrontWebhookState(STOREFRONT, [endpoint({ active: false })])
    expect(storefrontSyncHealth(paused, null)).toBe('paused')
    expect(storefrontSyncHealth(connected, null, true)).toBe('checking')
    expect(storefrontSyncHealth(connected, null)).toBe('unknown')
  })

  it("reads the storefront's answer", () => {
    expect(storefrontSyncHealth(connected, answered({ success: true }))).toBe('working')
    expect(storefrontSyncHealth(connected, answered({ response_code: 503 }))).toBe('key_missing')
    expect(storefrontSyncHealth(connected, answered({ response_code: 401 }))).toBe('key_mismatch')
    expect(storefrontSyncHealth(connected, answered({ response_code: 404 }))).toBe('unsupported')
    expect(storefrontSyncHealth(connected, answered({ response_code: null }))).toBe('unreachable')
  })
})
