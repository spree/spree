import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// Adds the company's number of this kind, or replaces it.
const vat = await client.companies.taxIdentifiers.set(
  'comp_86Rf07xd4z',
  { kind: 'eu_vat', value: 'DE123456789' },
  { token: '<token>' },
)

// endregion:example

export { vat }
