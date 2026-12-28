import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const sellerRole = await client.sellerRoles.update('srole_UkLWZg9DAJ', {
  permissions: ['write_products', 'write_media'],
})

// endregion:example

export { sellerRole }
