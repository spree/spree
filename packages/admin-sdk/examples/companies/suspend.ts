import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const company = await client.companies.suspend('comp_UkLWZg9DAJ')

// endregion:example

export { company }
