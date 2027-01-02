import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
// The fields to ask for at checkout, with their type, label and rules.
// They are order fields: the cart holds them until checkout completes, then
// they move to the order. There is no separate `cart` type to ask for.
const checkoutFields = await client.customFieldDefinitions.list({
  resource_type_eq: 'order',
})

// The fields to ask for at registration and in the customer's account.
const accountFields = await client.customFieldDefinitions.list({
  resource_type_eq: 'customer',
})

// The fields to ask for when a customer registers a company.
const companyFields = await client.customFieldDefinitions.list({
  resource_type_eq: 'company',
})

// endregion:example

export { accountFields, checkoutFields, companyFields }
