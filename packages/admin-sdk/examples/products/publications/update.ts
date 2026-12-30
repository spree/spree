import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const publication = await client.products.publications.update('prod_UkLWZg9DAJ', 'pp_UkLWZg9DAJ', {
  unpublished_at: '2027-01-01T00:00:00Z',
})

// endregion:example

export { publication }
