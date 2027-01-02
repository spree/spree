import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const invoice = await client.invoices.update('invc_UkLWZg9DAJ', {
  external_references: { ksef: '5252344078-20261203-0A1B2C3D4E5F-6A' },
})

// endregion:example

export { invoice }
