// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type OauthAuthorizationParams = {
  /** The application's client id. */
  client_id: string
  /** Must match what the application registered. */
  redirect_uri: string
  /** Always `code`. */
  response_type: string
  /** Space-delimited scopes, such as `dev.ucp.shopping.order:read`. */
  scope?: string
  state?: string
  /** PKCE challenge. Required: these clients are public. */
  code_challenge?: string
  /** Always `S256`. */
  code_challenge_method?: string
  /** RFC 8707: the storefront's `/mcp` address. */
  resource?: string
}
