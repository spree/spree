import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
await client.emailConfirmations.create({
  email: 'customer@example.com',
})
// endregion:example
