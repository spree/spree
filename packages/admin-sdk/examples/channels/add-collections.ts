import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Fills a channel added after the collections were created. `published_at`
// and `unpublished_at` are optional and apply to every collection listed.
const { count } = await client.channels.addCollections('ch_UkLWZg9DAJ', {
  collection_ids: ['coll_UkLWZg9DAJ', 'coll_gbHJdmfrXB'],
  published_at: '2026-12-01T08:00:00Z',
})

// endregion:example

export { count }
