import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
await client.customers.activities.delete('cust_UkLWZg9DAJ', 'act_UkLWZg9DAJ')

// endregion:example
