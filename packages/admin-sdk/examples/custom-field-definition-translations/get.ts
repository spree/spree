import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// The label in every locale. A choice field lists its choices under `children`.
const translations = await client.customFieldDefinitions.translations.get('cfdef_UkLWZg9DAJ')

// Save a translation of the label and of one choice in a single request.
await client.translations.batch([
  {
    resource_type: 'custom_field_definition',
    resource_id: translations.resource_id,
    values: { de: { label: 'Lagerzone' } },
  },
  {
    resource_type: 'custom_field_choice',
    resource_id: 'cfchoice_UkLWZg9DAJ',
    values: { de: { label: 'Zone Nord' } },
  },
])

// endregion:example

export { translations }
