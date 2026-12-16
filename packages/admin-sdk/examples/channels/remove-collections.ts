import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { count } = await client.channels.removeCollections('ch_UkLWZg9DAJ', {
  collection_ids: ['coll_UkLWZg9DAJ'],
})

// endregion:example

export { count }
