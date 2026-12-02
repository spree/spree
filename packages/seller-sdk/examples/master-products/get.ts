import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const product = await client.masterProducts.get('prod_UkLWZg9DAJ', 'option_types.option_values')

// endregion:example

export { product }
