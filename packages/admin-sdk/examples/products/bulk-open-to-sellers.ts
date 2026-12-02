import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Products a seller owns are skipped and counted in skipped_seller_owned_count.
const result = await client.products.bulkOpenToSellers({
  ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
})

// endregion:example

export { result }
