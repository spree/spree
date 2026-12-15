import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const orderReturn = await client.orders.returns.refund('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
  amount: '34.99',
  // Delivery charge given back with the goods, tax included.
  delivery_amount: '5.00',
  refund_method: 'original_payment',
})

// endregion:example

export { orderReturn }
