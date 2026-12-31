import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const { data: returns } = await client.returns.list({
  status_eq: 'requested',
  sort: '-created_at',
})

// endregion:example

export { returns }
