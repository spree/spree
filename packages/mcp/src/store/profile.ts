import type { Client, Store } from '@spree/sdk'
import { apiError, assertNoRetries, rateLimitedResponse, STORE_API_TIMEOUT_MS } from './handler'
import { isSpreeError } from './tools/tool'
import * as ucp from './ucp'

export type UcpProfile = ReturnType<typeof ucp.profile> & {
  /** The store's public signing key, which agents check its requests with. Left out when it has none. */
  keys?: NonNullable<Store['signing_jwk']>[]
}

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
 *
 * Anyone can fetch the profile, and the read names no shopper, so it counts
 * against the key's shared limit. Requests at the same moment share one read,
 * and its answer is kept for a short time, so a flood of profile requests
 * cannot use that limit up. The client must be created with `retry: false`,
 * as for the handler.
 */
export function buildUcpProfile({ client }: { client: Client }): Promise<UcpProfile | null> {
  assertNoRetries(client)
  const cached = profiles.get(client)
  if (cached && (cached.until === undefined || cached.until > Date.now())) return cached.profile

  // Each settlement touches only its own entry, so a read that forgetProfile
  // dropped, or that a newer read replaced, cannot put its answer back.
  const entry: ProfileEntry = { profile: Promise.resolve(null) }
  entry.profile = readProfile(client).then(
    (built) => {
      if (profiles.get(client) === entry) entry.until = Date.now() + PROFILE_TTL_MS
      return built
    },
    (error) => {
      if (profiles.get(client) === entry) profiles.delete(client)
      throw error
    },
  )
  profiles.set(client, entry)
  return entry.profile
}

/**
 * The answer for `GET /.well-known/ucp`: the profile, `404` when there is
 * none, the Store API's `429` with its Retry-After, or `502` when the Store
 * API cannot be read.
 */
export async function serveUcpProfile({ client }: { client: Client }): Promise<Response> {
  try {
    const profile = await buildUcpProfile({ client })
    return profile
      ? Response.json(profile, { headers: { 'cache-control': 'public, max-age=300' } })
      : new Response(null, { status: 404 })
  } catch (error) {
    if (isSpreeError(error) && error.status === 429) return rateLimitedResponse(error)
    // The error can name the API's address, so only its kind is logged.
    console.error(
      `@spree/mcp: the UCP profile could not be built (${isSpreeError(error) ? error.code : error instanceof Error ? error.name : 'unknown'}).`,
    )
    return apiError(502, 'bad_gateway', "The store's API did not answer. Try again in a moment.")
  }
}

async function readProfile(client: Client): Promise<UcpProfile | null> {
  const store = await client.store.get({ signal: AbortSignal.timeout(STORE_API_TIMEOUT_MS) })
  if (store.server_side_key !== true || !store.storefront_url) return null

  const { data: methods } = await client.agentPaymentMethods.list({
    signal: AbortSignal.timeout(STORE_API_TIMEOUT_MS),
  })
  const profile = ucp.profile(mcpAddress(store.storefront_url), ucp.paymentHandlers(methods))
  return store.signing_jwk ? { ...profile, keys: [store.signing_jwk] } : profile
}

/** Drops the kept profile, so the next request reads the store again: the handler found the key refused. */
export function forgetProfile(client: Client): void {
  profiles.delete(client)
}

const PROFILE_TTL_MS = 30_000
/** A read in flight has no `until`; a finished one is kept until then. */
interface ProfileEntry {
  profile: Promise<UcpProfile | null>
  until?: number
}
const profiles = new WeakMap<Client, ProfileEntry>()

/** The one address agents reach the store at. */
export function mcpAddress(storefrontUrl: string): string {
  return `${storefrontUrl.replace(/\/+$/, '')}/mcp`
}
