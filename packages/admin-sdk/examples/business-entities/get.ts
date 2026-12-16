import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const businessEntity = await client.businessEntities.get('bent_UkLWZg9DAJ')

// endregion:example

export { businessEntity }
