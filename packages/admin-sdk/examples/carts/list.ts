import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: carts } = await client.carts.list({
  with_status: ['abandoned'],
  email_present: true,
  sort: '-created_at',
})

// endregion:example

export { carts }
