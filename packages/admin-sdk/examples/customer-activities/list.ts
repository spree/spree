import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const activities = await client.customers.activities.list('cust_UkLWZg9DAJ', {
  expand: ['actor'],
})

// endregion:example

export { activities }
