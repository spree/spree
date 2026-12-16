import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: sellerRoles } = await client.sellerRoles.list()

// endregion:example

export { sellerRoles }
