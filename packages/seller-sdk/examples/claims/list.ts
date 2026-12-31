import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const { data: claims } = await client.claims.list({
  status_eq: 'open',
  sort: '-created_at',
})

// endregion:example

export { claims }
