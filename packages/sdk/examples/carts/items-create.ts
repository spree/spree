import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const cart = await client.carts.items.create(
  'cart_abc123',
  {
    variant_id: 'variant_abc123',
    quantity: 2,
    // What the shopper typed for this product, from its `line_item_fields`.
    // Two adds with different values become two lines.
    custom_fields: [{ key: 'custom.engraving', value: 'Anna' }],
  },
  {
    spreeToken: '<cart-token>',
  },
)

// endregion:example

export { cart }
