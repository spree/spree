import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// The roles the signed-in member may give, for a role picker.
const { data: roles } = await client.companies.roles.list(
  'comp_86Rf07xd4z',
  {},
  { token: '<token>' },
)

// endregion:example

export { roles }
