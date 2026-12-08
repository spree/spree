// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type ApiKeyCreateParams = {
  name: string
  key_type: 'publishable' | 'secret'
  /**
   * Required for secret keys. You can only grant scopes you hold yourself. Fixed once created: to
   * change them, create a new key and revoke the old one.
   */
  scopes?: string[]
  /**
   * Binds a publishable key to one channel of the store (`ch_...`), so it rejects requests for
   * other channels. Fixed once created; omit it for a store-wide key.
   */
  channel_id?: string
  /**
   * Ignored on secret keys. Marks a key kept on a server, such as a server-rendered storefront,
   * which may then send each shopper's IP address in the `X-Spree-Buyer-IP` header so rate limits
   * count shoppers separately. Defaults to `true` for a new publishable key. Set it to `false` for
   * a key shipped to a browser or app: anyone holding a server-side key can choose the address they
   * are counted under. Only a signed-in staff member can turn it on: a request made with an API key
   * gets a 403 for it, and the publishable keys it creates default to `false`. Turning it on emails
   * every store admin.
   */
  server_side?: boolean
}
