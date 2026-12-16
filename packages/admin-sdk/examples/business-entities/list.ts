import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: businessEntities } = await client.businessEntities.list()

// endregion:example

export { businessEntities }
