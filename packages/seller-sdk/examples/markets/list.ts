import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
const { data: markets } = await client.markets.list()
const [market] = markets

// Sell everywhere except the first market, when the store has one.
if (market) {
  await client.products.update('prod_86Rf07xd4z', {
    market_availability: 'all_except',
    market_ids: [market.id],
  })
}

// endregion:example

export { markets }
