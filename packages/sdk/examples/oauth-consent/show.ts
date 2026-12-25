import { createClient } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: '<api-key>',
})

// region:example
const request = await client.oauth.authorization(
  {
    client_id: 'https://agent.example/client.json',
    redirect_uri: 'https://agent.example/callback',
    response_type: 'code',
    scope: 'dev.ucp.shopping.order:read dev.ucp.shopping.cart:manage',
    state: 'af0ifjsldkj',
    code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    code_challenge_method: 'S256',
    resource: 'https://your-store.com/mcp',
  },
  {
    token: '<token>',
  },
)

// endregion:example

export { request }
