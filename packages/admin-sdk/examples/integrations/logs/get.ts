import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const log = await client.integrations.logs.get('int_UkLWZg9DAJ', 'intlog_UkLWZg9DAJ')

// endregion:example

export { log }
