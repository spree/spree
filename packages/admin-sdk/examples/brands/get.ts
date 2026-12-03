import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const brand = await client.brands.get('brand_1234567890')

// endregion:example

export { brand }
