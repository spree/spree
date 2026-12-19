import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const optionType = await client.optionTypes.create({
  label: 'Material',
  kind: 'dropdown',
})

// endregion:example

export { optionType }
