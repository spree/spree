import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Every company has the built-in `admin` and `buyer` roles.
const { data: roles } = await client.companies.roles.list('comp_86Rf07xd4z')

// endregion:example

export { roles }
