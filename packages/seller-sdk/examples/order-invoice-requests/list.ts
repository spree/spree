import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const { data: invoiceRequests } = await client.orders.invoiceRequests.list('or_UkLWZg9DAJ', {
  status_eq: 'open',
})

// endregion:example

export { invoiceRequests }
