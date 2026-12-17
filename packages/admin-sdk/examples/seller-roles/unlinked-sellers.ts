import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: unlinkedSellers } = await client.sellerRoles.unlinkedSellers.list('srole_UkLWZg9DAJ')

// endregion:example

export { unlinkedSellers }
