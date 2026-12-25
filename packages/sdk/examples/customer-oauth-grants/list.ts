import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const grants = await client.customer.oauthGrants.list(
  {},
  {
    token: '<token>',
  },
)

// endregion:example

export { grants }
