import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const { data: invoiceRequests } = await client.orders.invoiceRequests.list('or_abc123', {
  token: '<token>',
})

// endregion:example

export { invoiceRequests }
