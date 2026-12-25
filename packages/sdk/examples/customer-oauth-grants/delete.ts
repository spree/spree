import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
await client.customer.oauthGrants.delete('oauthtok_UkLWZg9DAJ', {
  token: '<token>',
})
// endregion:example
