import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const dataFeed = await client.dataFeeds.get('df_UkLWZg9DAJ', { expand: ['files'] })

// endregion:example

export { dataFeed }
