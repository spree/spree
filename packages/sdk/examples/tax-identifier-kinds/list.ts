import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// The kinds a form can offer, named in the language of the request.
const { data: kinds } = await client.taxIdentifierKinds.list({ locale: 'de' })

// endregion:example

export { kinds }
