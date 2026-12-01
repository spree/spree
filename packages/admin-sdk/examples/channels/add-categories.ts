import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Fills a channel added after the categories were created. `published_at`
// and `unpublished_at` are optional and apply to every category listed.
const { count } = await client.channels.addCategories('ch_UkLWZg9DAJ', {
  category_ids: ['ctg_UkLWZg9DAJ', 'ctg_gbHJdmfrXB'],
})

// endregion:example

export { count }
