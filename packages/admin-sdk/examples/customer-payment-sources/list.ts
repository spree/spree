import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: sources } = await client.customers.paymentSources.list('cus_UkLWZg9DAJ')

// endregion:example

export { sources }
