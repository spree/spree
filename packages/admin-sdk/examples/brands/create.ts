import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const brand = await client.brands.create({ name: 'Bosch' })

// endregion:example

export { brand }
