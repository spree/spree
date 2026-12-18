import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const storefrontWebhook = await client.store.storefrontWebhook.get()

// endregion:example

export { storefrontWebhook }
