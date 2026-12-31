import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const vat = await client.companies.taxIdentifiers.get('comp_86Rf07xd4z', 'eu_vat', {
  token: '<token>',
})

// endregion:example

export { vat }
