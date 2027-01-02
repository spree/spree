import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// A division answers with the numbers of the company it belongs to.
const { data: taxNumbers } = await client.companies.taxIdentifiers.list('comp_86Rf07xd4z', {
  token: '<token>',
})

// endregion:example

export { taxNumbers }
