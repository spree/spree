import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const businessEntity = await client.businessEntities.create({
  name: 'Northwind France SAS',
  registration_number: '552 100 554 RCS Paris',
  invoice_number_format: 'FA-{year}-{number}',
  consumer_document: 'receipt',
  address: {
    address1: '12 rue de la Paix',
    city: 'Paris',
    postal_code: '75002',
    country_code: 'FR',
  },
  tax_identifiers: [{ kind: 'eu_vat', value: 'FR40303265045' }],
  external_references: { avalara: 'NORTHWINDFR' },
})

// endregion:example

export { businessEntity }
