import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// The seller sees the reason, changes the offer and submits it again.
const variant = await client.products.variants.reject('prod_86Rf07xd4z', 'variant_k5nR8xLq', {
  reason: 'The price is above the marketplace limit',
})

// endregion:example

export { variant }
