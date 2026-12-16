import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const member = await client.sellers.team.update('sel_UkLWZg9DAJ', 'admin_UkLWZg9DAJ', {
  role_ids: ['role_UkLWZg9DAJ'],
})

// endregion:example

export { member }
