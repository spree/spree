import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const offer = await client.variants.get('variant_UkLWZg9DAJ', 'prices,stock_levels,product')

// endregion:example

export { offer }
