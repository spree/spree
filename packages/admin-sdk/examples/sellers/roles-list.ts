import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: roles } = await client.sellers.roles.list('sel_UkLWZg9DAJ')

// endregion:example

export { roles }
