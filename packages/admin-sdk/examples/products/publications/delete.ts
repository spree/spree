import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
await client.products.publications.delete('prod_UkLWZg9DAJ', 'pp_UkLWZg9DAJ')

// endregion:example
