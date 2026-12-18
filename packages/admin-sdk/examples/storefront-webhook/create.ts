import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Creates the storefront's webhook endpoint and returns its secret once:
// set it as SPREE_WEBHOOK_SECRET in the storefront's environment.
const storefrontWebhook = await client.store.storefrontWebhook.create()
const signingSecret = storefrontWebhook.endpoint?.secret_key

// endregion:example

export { signingSecret, storefrontWebhook }
