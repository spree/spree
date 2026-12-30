import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const auth = await client.customers.create({
  email: 'newuser@example.com',
  password: 'password123',
  password_confirmation: 'password123',
  first_name: 'John',
  last_name: 'Doe',
  phone: '+1234567890',
  accepts_email_marketing: true,
  metadata: { source: 'storefront' },
  // Fields the customer filled in at registration. Each key is the `full_key`
  // of a definition from `client.customFieldDefinitions.list()`.
  custom_fields: [
    { key: 'profile.birthday', value: '1990-05-14' },
    { key: 'profile.preferred_contact', value: 'email' },
  ],
  // Leave out unless the customer also registers a company, where the store's
  // `company_registration` is on.
  company: {
    name: 'Nowak Tools sp. z o.o.',
    registration: { vat_number: 'PL1234567890' },
  },
})

// endregion:example

export { auth }
