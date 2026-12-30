import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const member = await client.companies.memberships.update('comp_86Rf07xd4z', 'cmem_UkLWZg9DAJ', {
  role_id: 'crole_k5nR8xLq',
})

// endregion:example

export { member }
