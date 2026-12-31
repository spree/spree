import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const sales = await client.dashboard.sales({
  since: '2026-01-01',
  until: '2026-01-31',
})

// endregion:example

export { sales }
