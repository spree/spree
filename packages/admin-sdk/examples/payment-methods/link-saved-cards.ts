import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const sync = await client.paymentMethods.linkSavedCards('pm_UkLWZg9DAJ')
// Poll until sync.status is 'completed' or 'failed':
const latest = await client.paymentMethods.savedCardSyncs.get('pm_UkLWZg9DAJ', sync.id)

// endregion:example

export { latest }
