import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Every seller gets the role at once, ready to give to a teammate.
const sellerRole = await client.sellerRoles.create({
  name: 'Catalog',
  description: 'Lists products and keeps stock up to date.',
  permissions: ['write_products', 'write_media', 'write_stock'],
})

// endregion:example

export { sellerRole }
