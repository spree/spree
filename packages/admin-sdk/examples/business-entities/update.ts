import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const businessEntity = await client.businessEntities.update('bent_UkLWZg9DAJ', {
  registration_number: 'HRB 123456',
  default: true,
})

// endregion:example

export { businessEntity }
