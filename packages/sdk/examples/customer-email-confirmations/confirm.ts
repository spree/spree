import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
await client.emailConfirmations.confirm('confirmation-token-from-email')
// endregion:example
