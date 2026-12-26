import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const dataFeed = await client.dataFeeds.update('df_UkLWZg9DAJ', {
  active: false,
})

// endregion:example

export { dataFeed }
