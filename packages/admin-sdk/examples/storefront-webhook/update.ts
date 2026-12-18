import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Points the endpoint at an old storefront URL to the current one, or adds the
// events the endpoint at the storefront URL misses. It keeps its secret.
const storefrontWebhook = await client.store.storefrontWebhook.update()

// endregion:example

export { storefrontWebhook }
