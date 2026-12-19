import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: publications } = await client.products.publications.list('prod_UkLWZg9DAJ')

// endregion:example

export { publications }
