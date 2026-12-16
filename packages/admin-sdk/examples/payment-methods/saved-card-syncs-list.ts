import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: syncs } = await client.paymentMethods.savedCardSyncs.list('pm_UkLWZg9DAJ')

// endregion:example

export { syncs }
