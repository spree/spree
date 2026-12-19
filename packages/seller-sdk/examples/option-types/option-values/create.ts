import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const optionValue = await client.optionTypes.optionValues.create('opt_UkLWZg9DAJ', {
  label: 'Navy blue',
  color_code: '#000080',
})

// endregion:example

export { optionValue }
