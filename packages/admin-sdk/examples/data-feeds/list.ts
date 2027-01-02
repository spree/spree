import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: dataFeeds } = await client.dataFeeds.list({ expand: ['files'] })

// endregion:example

export { dataFeeds }
