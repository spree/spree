import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const { data: paymentMethods } = await client.agentPaymentMethods.list()

// endregion:example

export { paymentMethods }
