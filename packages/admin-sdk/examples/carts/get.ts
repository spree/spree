import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const cart = await client.carts.get('cart_UkLWZg9DAJ', { expand: ['customer'] })

// endregion:example

export { cart }
