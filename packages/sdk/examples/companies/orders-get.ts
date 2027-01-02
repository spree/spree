import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// Whoever placed it. Compare `order.buyer?.id` with the signed-in customer's id.
const order = await client.companies.orders.get(
  'comp_86Rf07xd4z',
  'or_abc123',
  {},
  { token: '<token>' },
)

// endregion:example

export { order }
