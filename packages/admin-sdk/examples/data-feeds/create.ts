import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const dataFeed = await client.dataFeeds.create({
  type: 'google',
  name: 'Google Shopping',
  slug: 'google-shopping',
})

// endregion:example

export { dataFeed }
