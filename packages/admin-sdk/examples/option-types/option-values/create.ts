import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const optionValue = await client.optionTypes.optionValues.create('opt_UkLWZg9DAJ', {
  label: 'Navy blue',
  color_code: '#000080',
})

// endregion:example

export { optionValue }
