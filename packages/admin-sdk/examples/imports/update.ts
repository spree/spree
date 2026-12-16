import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// Only while the import is in `mapping`. The file scan runs again, so poll
// `scan.status` before reading the preflight summary.
const productImport = await client.imports.update('imp_UkLWZg9DAJ', {
  preset: 'shopify',
  options: { currency: 'EUR' },
  update_existing: false,
})

// endregion:example

export { productImport }
