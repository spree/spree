import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: brands } = await client.brands.list({ search: 'Bosch' })

// endregion:example

export { brands }
