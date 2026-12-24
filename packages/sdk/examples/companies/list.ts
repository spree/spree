import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// Every company the buyer may act for, divisions included. Gate pages on
// `permissions`, never on a role name.
const { data: companies } = await client.companies.list({}, { token: '<token>' })
const canManageMembers = companies[0]?.permissions?.includes('write_company_members')

// endregion:example

export { canManageMembers, companies }
