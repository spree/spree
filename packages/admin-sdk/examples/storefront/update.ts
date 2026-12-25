import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// The first time, the answer carries the key to set as SPREE_WEBHOOK_SECRET
// in the storefront's environment variables.
const { secret_key } = await client.storefront.update({
  storefront_url: 'https://shop.example.com',
})

// endregion:example

export { secret_key }
