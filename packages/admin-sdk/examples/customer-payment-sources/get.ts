import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const source = await client.customers.paymentSources.get('cus_UkLWZg9DAJ', 'psrc_UkLWZg9DAJ')

// endregion:example

export { source }
