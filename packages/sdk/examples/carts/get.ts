import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const cart = await client.carts.get(
  'cart_abc123',
  { expand: ['custom_fields'] },
  { spreeToken: '<cart-token>' },
)

// endregion:example

export { cart }
