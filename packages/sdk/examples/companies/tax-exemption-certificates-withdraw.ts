import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
await client.companies.taxExemptionCertificates.withdraw('comp_86Rf07xd4z', 'cert_86Rf07xd4z', {
  token: '<token>',
})

// endregion:example
