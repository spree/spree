import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const { data: logs } = await client.integrations.logs.list('int_UkLWZg9DAJ', {
  failed: true,
})

// endregion:example

export { logs }
