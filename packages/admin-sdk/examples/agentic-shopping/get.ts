import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
const guide = await client.agenticShopping.get()
const unfinished = guide.steps.filter((step) => step.status === 'needs_action')

// endregion:example

export { guide, unfinished }
