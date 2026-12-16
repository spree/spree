import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const sync = await client.paymentMethods.savedCardSyncs.get('pm_UkLWZg9DAJ', 'cardsync_gbHJdmfrXB')

// endregion:example

export { sync }
