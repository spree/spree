import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const result = await client.paymentMethods.testAgentPayment('pm_UkLWZg9DAJ')

// endregion:example

export { result }
