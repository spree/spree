import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const member = await client.companies.members.update(
  'comp_86Rf07xd4z',
  'cmem_UkLWZg9DAJ',
  { role_id: 'crole_k5nR8xLq' },
  { token: '<token>' },
)

// endregion:example

export { member }
