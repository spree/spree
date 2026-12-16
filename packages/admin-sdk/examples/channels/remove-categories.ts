import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Hides the categories, and their subcategories, on this channel.
const { count } = await client.channels.removeCategories('ch_UkLWZg9DAJ', {
  category_ids: ['ctg_UkLWZg9DAJ'],
})

// endregion:example

export { count }
