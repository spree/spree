import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const cart = await client.carts.update(
  'cart_abc123',
  {
    email: 'customer@example.com',
    shipping_address: {
      first_name: 'John',
      last_name: 'Doe',
      address1: '123 Main St',
      city: 'New York',
      postal_code: '10001',
      country_code: 'US',
      state_abbr: 'NY',
    },
    // What the shopper filled in at checkout. A blank value removes a field,
    // and fields not named here are left as they are.
    custom_fields: [{ key: 'checkout.delivery_date', value: '2026-12-18' }],
  },
  {
    spreeToken: '<cart-token>',
  },
)

// endregion:example

export { cart }
