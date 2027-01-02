// The RFC 8414 document a storefront serves as its own, so that a shopping
// agent signs customers in there. A storefront holds a publishable key and no
// Admin API credential, so it fetches this directly rather than through the SDK.

// region:example
const response = await fetch('https://your-store.com/api/v3/oauth/authorization-server/store', {
  headers: { 'x-spree-api-key': 'pk_xxx' },
})
const metadata = await response.json()

// endregion:example

export { metadata }
