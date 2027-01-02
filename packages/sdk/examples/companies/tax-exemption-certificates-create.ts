import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
declare const file: Blob

const upload = await client.companies.taxExemptionCertificates.upload(
  'comp_86Rf07xd4z',
  file,
  {},
  { token: '<token>' },
)

// Waits for the store's review, and exempts nothing until then.
const certificate = await client.companies.taxExemptionCertificates.create(
  'comp_86Rf07xd4z',
  {
    certificate_number: 'TX-RESALE-0042',
    tax_exemption_reason_id: 'txr_86Rf07xd4z',
    country_code: 'US',
    state_code: 'TX',
    document_signed_id: upload.signed_id,
  },
  { token: '<token>' },
)

// endregion:example

export { certificate }
