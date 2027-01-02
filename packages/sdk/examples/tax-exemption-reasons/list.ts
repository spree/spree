import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const { data: reasons } = await client.taxExemptionReasons.list({ token: '<token>' })

// endregion:example

export { reasons }
