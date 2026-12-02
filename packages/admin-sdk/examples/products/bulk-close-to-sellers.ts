import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Offers already listed against these products stay.
const result = await client.products.bulkCloseToSellers({
  ids: ['prod_UkLWZg9DAJ'],
})

// endregion:example

export { result }
