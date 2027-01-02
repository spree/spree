import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const { data: certificates } = await client.companies.taxExemptionCertificates.list(
  'comp_86Rf07xd4z',
  {},
  { token: '<token>' },
)

// `active`, not `status`, tells whether one exempts orders now.
const applying = certificates.filter((certificate) => certificate.active)

// endregion:example

export { applying }
