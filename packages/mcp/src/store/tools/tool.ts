import type { SpreeError } from '@spree/sdk'
import type { Json } from '../../json'
import type { StoreOperations } from '../store'
import type { CartCredentials } from '../storefront-link'

/** A JSON Schema, as a tool's input is described to the agent. */
export type JsonSchema = Json

/** The links to the storefront's pages for a cart. */
export interface StorefrontLinks {
  /**
   * The link that opens a cart in the storefront's checkout, for a UCP
   * `continue_url`. Null when the store has no storefront URL setting, the
   * setting is plain http outside local development, or the host's
   * `checkoutPath` is missing or failed.
   */
  checkoutUrl(cart: CartCredentials): string | null
  /**
   * The link to the order a cart became, for a UCP `permalink_url`. Null as
   * for `checkoutUrl`, with the host's `orderPath`.
   */
  orderUrl(cart: CartCredentials): string | null
  /**
   * The link to one of the store's policies, by its slug: the storefront URL
   * setting followed by `/policies/<slug>`, where the Spree storefront shows
   * it. Null when that setting is missing or plain http outside local
   * development.
   */
  policyUrl(slug: string): string | null
}

/**
 * What a tool runs with. Nothing here depends on MCP: UCP's REST binding will
 * call the same tools, reading `meta` from its own headers.
 */
export interface StoreToolContext<Context = unknown> extends StorefrontLinks {
  /** The Store API operations, and nothing else. */
  store: StoreOperations
  /** UCP request metadata, such as the agent's profile address. */
  meta?: Json
  /**
   * The agent's own UCP profile, which says how it can pay. Undefined when it
   * named none, and null when the one it named cannot be read. Never throws.
   */
  agentProfile(): Promise<Json | null | undefined>
  /** Whether this server offers `complete_checkout`, which a host may leave out. */
  canComplete: boolean
  /** The host's `context` option, the same object on every call. */
  context: Context
  /**
   * Aborts when the agent's request is cancelled or runs out of time. Pass
   * it to any other service a tool calls; `store` calls already carry it.
   */
  signal: AbortSignal
}

/**
 * A tool's answer. One carrying `error` is the tool refusing: the agent reads
 * the message and corrects itself. A UCP error is a normal answer.
 */
export type StoreToolResult = Json & { error?: string }

export interface StoreTool<Context = unknown> {
  name: string
  title?: string
  description: string
  inputSchema: JsonSchema
  /** What the tool changes, for clients that ask before a change. Left out by one that only reads. */
  effect?: 'create' | 'update' | 'delete'
  call(input: StoreToolContext<Context>, args: Json): Promise<StoreToolResult>
}

export const UNREADABLE_ARGUMENTS =
  "The store could not read these arguments. Check filters and sort against this tool's description and try again."

export const SIGN_IN_REQUIRED =
  'This store shows its catalog to signed-in shoppers only, and signing in through an agent is not offered yet. ' +
  'Send the shopper to the store to sign in and shop there.'

export const UNAVAILABLE = 'The store did not answer in time. Try again in a moment.'

/** What went wrong with a Store API call, in words an agent can act on. */
export interface Refusal {
  status?: number
  code: string
  /** The Store API's more exact code, for an error whose `code` covers several cases. */
  detail?: string
  message: string
}

/**
 * Whether the Store API refused the storefront's own key or its setup rather
 * than the shopper: a 401 other than the sign-in a store that shows its
 * catalog to signed-in shoppers only asks for (a revoked key is
 * `invalid_token`), or a 403 other than one record the shopper may not read
 * (an inactive channel is `channel_inactive`).
 */
export function isKeyRefusal(value: unknown): value is SpreeError {
  if (!isSpreeError(value)) return false
  if (value.status === 401) return value.code !== 'authentication_required'
  return value.status === 403 && value.code !== 'access_denied'
}

/**
 * A Store API call's failure as a refusal. A 401 here is the store asking for
 * a signed-in shopper. A refused key is the store's own trouble, and reaches
 * the agent only beside a cart already saved: the handler answers 502 for any
 * other (see isKeyRefusal). An argument the API could not read comes back as a
 * Ruby exception's text, which tells a model nothing, so it gets a message of
 * its own.
 */
export function refusalFor(caught: unknown): Refusal {
  const keyRefused: boolean = isKeyRefusal(caught)
  if (!isSpreeError(caught) || keyRefused) return { code: 'unavailable', message: UNAVAILABLE }
  if (caught.status === 401) return { status: 401, code: caught.code, message: SIGN_IN_REQUIRED }
  if (caught.code === 'invalid_request')
    return { status: caught.status, code: caught.code, message: UNREADABLE_ARGUMENTS }
  if (caught.status >= 500 || caught.code === 'http_error') {
    return { status: caught.status, code: 'unavailable', message: UNAVAILABLE }
  }
  const detail: unknown = caught.details?.code
  return {
    status: caught.status,
    code: caught.code,
    ...(typeof detail === 'string' && { detail }),
    message: caught.message,
  }
}

export function locale(value: unknown): string | undefined {
  return typeof value === 'string' && value !== '' ? value : undefined
}

/**
 * Whether a value is a Store API error. Checked by shape, not class: the
 * storefront's client may come from another copy of @spree/sdk than this
 * package resolves.
 */
export function isSpreeError(value: unknown): value is SpreeError {
  return (
    value instanceof Error &&
    value.name === 'SpreeError' &&
    typeof (value as SpreeError).status === 'number' &&
    typeof (value as SpreeError).code === 'string'
  )
}
