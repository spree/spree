import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const cart = await client.carts.items.update(
  'cart_abc123',
  'li_abc123',
  {
    quantity: 5,
    // Changes the values on this line; fields not named keep theirs.
    custom_fields: [{ key: 'custom.engraving', value: 'Ben' }],
  },
  {
    spreeToken: '<cart-token>',
  },
)

// endregion:example

export { cart }
