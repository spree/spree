import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Gives owners who were narrowed by hand back what was taken away.
const sellerRole = await client.sellerRoles.linkSellers('srole_UkLWZg9DAJ')

// endregion:example

export { sellerRole }
