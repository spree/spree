import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// Create an empty cart
const cart = await client.carts.create()

// Create a cart with items
const cartWithItems = await client.carts.create({
  items: [{ variant_id: 'variant_abc123', quantity: 2 }],
})

// Create a cart with custom fields the shopper filled in. Each key is the
// `full_key` of a definition from `client.customFieldDefinitions.list()`.
const cartWithCustomFields = await client.carts.create({
  items: [{ variant_id: 'variant_abc123', quantity: 1 }],
  custom_fields: [
    { key: 'checkout.delivery_date', value: '2026-12-18' },
    { key: 'checkout.gift_message', value: 'Happy birthday, Anna!' },
  ],
})

// endregion:example

export { cart, cartWithCustomFields, cartWithItems }
