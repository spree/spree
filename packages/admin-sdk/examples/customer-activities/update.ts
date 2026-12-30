import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const comment = await client.customers.activities.update('cust_UkLWZg9DAJ', 'act_UkLWZg9DAJ', {
  body: 'Prefers calls after 6pm.',
})

// endregion:example

export { comment }
