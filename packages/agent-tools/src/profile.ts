import type { Client } from '@spree/sdk'
import * as ucp from './ucp'

export type UcpProfile = ReturnType<typeof ucp.profile>

/**
 * The store's UCP profile, which the storefront serves at `/.well-known/ucp`.
 * It names the storefront's `/mcp` as the endpoint: the store record's
 * `storefront_url` followed by `/mcp`, never the address the host received the
 * request on, which behind a proxy may be an internal one.
 *
 * Answers null, which the storefront serves as 404, when the store has no
 * storefront URL setting (it has no address to give an agent) or when the
 * client's key is not server-side. A Store API failure is thrown, as the SDK
 * throws it.
 */
export async function buildUcpProfile({ client }: { client: Client }): Promise<UcpProfile | null> {
  const store = await client.store.get()
  if (store.server_side_key !== true || !store.storefront_url) return null

  return ucp.profile(mcpAddress(store.storefront_url))
}

/** The one address agents reach the store at. */
export function mcpAddress(storefrontUrl: string): string {
  return `${storefrontUrl.replace(/\/+$/, '')}/mcp`
}
