import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { secret_key } = await client.storefront.renewKey()

// endregion:example

export { secret_key }
