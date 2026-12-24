import { isIP } from 'node:net'
import type { McpHttpHandler, Server } from '@modelcontextprotocol/server'
import {
  createMcpHandler,
  isLegacyRequest,
  WebStandardStreamableHTTPServerTransport,
} from '@modelcontextprotocol/server'
import type { Client, SpreeError, Store } from '@spree/sdk'
import type { Json } from '../json'
import { createAgentProfiles } from './agent-profiles'
import { forgetProfile } from './profile'
import { buildServer } from './server'
import { createSignatureCheck, type SignatureCheck } from './signed-calls'
import { bindStore } from './store'
import {
  type CartCredentials,
  type CheckoutPath,
  type OrderPath,
  policyLink,
  storefrontLink,
} from './storefront-link'
import { checkTools, defaultStoreTools } from './tools/define'
import type { StorefrontLinks, StoreTool } from './tools/tool'
import { isKeyRefusal, isSpreeError } from './tools/tool'
import { agentProfile } from './ucp'

export interface StoreMcpHandlerOptions<Context = undefined> {
  /**
   * A `@spree/sdk` Store API client, created with the storefront's server-side
   * publishable key and `retry: false`: a tool makes a fixed number of calls,
   * and a Store API 429 goes straight back to the agent with its Retry-After.
   */
  client: Client
  /**
   * The agent's address, read the way the storefront reads a shopper's: only
   * from a proxy the host trusts (the rightmost trusted hop), never from a
   * header the agent wrote. It is the agent's rate limit key.
   */
  getCallerAddress: (
    request: Request,
  ) => string | null | undefined | Promise<string | null | undefined>
  /**
   * The channel the storefront uses for a guest on its default surface, when
   * it names one. Never a gated surface's, such as wholesale.
   */
  channel?: string
  /**
   * The largest request body accepted, in bytes, when the Store API is set to
   * a lower limit than its default of 100 KB. It cannot be raised past that.
   */
  maxBodyBytes?: number
  /**
   * The tools an agent is offered: `defaultStoreTools` unless given. Add your
   * own from `defineStoreTool`, leave one out, or replace one by name.
   */
  tools?: readonly StoreTool<Context>[]
  /** Passed to every tool as `ctx.context`, such as a client for your own endpoints. */
  context?: Context
  /**
   * The path of the storefront page that hands an agent's cart to the buyer,
   * with the cart's id and token in it, such as
   * ``({ id, token }) => `/cart/resume?${new URLSearchParams({ id, token })}` ``.
   * The store's storefront URL setting goes in front of it. Tools read the
   * whole link from `ctx.checkoutUrl`; without this option they get none.
   */
  checkoutPath?: CheckoutPath
  /**
   * The path of the storefront page that shows an order, from the id and token
   * of the cart it came from, such as
   * ``({ id, token }) => `/orders/view?${new URLSearchParams({ id, token })}` ``.
   * The Store API reads the order with the same two values. Agents get the
   * link as the order's `permalink_url`, which UCP requires, and tools read it
   * from `ctx.orderUrl`; without this option there is none.
   */
  orderPath?: OrderPath
}

/** The Store API's own request size limit, by default. */
export const MAX_BODY_BYTES = 102_400
/** How long one Store API call may take, so a slow one cannot hold the storefront's server. */
export const STORE_API_TIMEOUT_MS = 15_000
/** How long one agent request may take in all, however many Store API calls its tool makes. */
export const REQUEST_TIMEOUT_MS = 30_000
/** The part of it kept for the answer: a call made after a cart was saved ends this much sooner. */
export const ANSWER_RESERVE_MS = 3_000
/** How long the package trusts its last read of whether its key works. */
const KEY_CHECK_TTL_MS = 30_000

const KEY_REFUSED =
  "The store's agent server is not set up correctly, so it cannot answer agents right now."
const NO_ANSWER = "The store's API did not answer. Try again in a moment."

type KeyCheck =
  | { ok: true; store: Store }
  | { ok: false; response: () => Response; cache: boolean; rateLimited?: boolean }

/**
 * The store MCP server, as a handler a storefront mounts at `POST /mcp`. It
 * takes a standard `Request` and answers with a `Response`, so any framework
 * on the Node.js runtime can mount it.
 */
export function createStoreMcpHandler<Context = undefined>(
  options: StoreMcpHandlerOptions<Context>,
): (request: Request) => Promise<Response> {
  const {
    client,
    getCallerAddress,
    channel,
    maxBodyBytes = MAX_BODY_BYTES,
    tools = defaultStoreTools as readonly StoreTool<Context>[],
    context = undefined as Context,
    checkoutPath,
    orderPath,
  } = options
  assertNoRetries(client)
  for (const [name, path] of Object.entries({ checkoutPath, orderPath })) {
    if (path !== undefined && typeof path !== 'function') {
      throw new TypeError(`@spree/mcp: ${name} must be a function of the cart.`)
    }
  }
  checkTools(tools)
  if (!Number.isInteger(maxBodyBytes) || maxBodyBytes <= 0 || maxBodyBytes > MAX_BODY_BYTES) {
    throw new RangeError(
      `@spree/mcp: maxBodyBytes must be a whole number of bytes from 1 to ${MAX_BODY_BYTES}.`,
    )
  }
  const checkKey = keyChecker(client, channel)
  const agentProfiles = createAgentProfiles()
  const checkSignature = createSignatureCheck(
    tools.map((tool) => tool.name),
    agentProfiles,
  )

  return async (request) => {
    // No server-to-client stream and no session to end.
    if (request.method !== 'POST')
      return new Response(null, { status: 405, headers: { Allow: 'POST' } })

    const deadline = AbortSignal.any([request.signal, AbortSignal.timeout(REQUEST_TIMEOUT_MS)])
    const followUpDeadline = AbortSignal.timeout(REQUEST_TIMEOUT_MS - ANSWER_RESERVE_MS)

    // Signing in is not offered yet, so a token is a credential for another
    // surface. 400, not 401: a 401 tells a chat app to start a sign-in that
    // does not exist.
    if (request.headers.has('authorization')) {
      return apiError(
        400,
        'invalid_request',
        'This server takes no credentials: signing in is not supported here yet, so remove the Authorization ' +
          "header. The store's back office has its own MCP server, on the store's API at /api/v3/admin/mcp.",
      )
    }

    let callerAddress: string | null | undefined
    try {
      callerAddress = await untilAborted(Promise.resolve(getCallerAddress(request)), deadline)
    } catch (error) {
      if (!deadline.aborted) throw error
      return apiError(
        504,
        'gateway_timeout',
        'The store could not tell where this request came from in time.',
      )
    }
    if (typeof callerAddress !== 'string' || isIP(callerAddress) === 0) {
      console.error(
        '@spree/mcp: getCallerAddress returned no single IP address, so the request was refused. It must ' +
          "return the agent's address as a proxy the host trusts reported it.",
      )
      return apiError(
        500,
        'caller_address_unknown',
        'The store could not tell where this request came from.',
      )
    }

    const bytes = await readBody(request, maxBodyBytes, deadline)
    if (bytes === TOO_LARGE) return apiError(413, 'request_too_large', 'Request body too large')
    if (bytes === TIMED_OUT)
      return apiError(408, 'request_timeout', 'The request body took too long to arrive.')
    const body = new TextDecoder().decode(bytes)

    let message: unknown
    try {
      message = JSON.parse(body)
    } catch {
      return rpcError(400, -32_700, 'Parse error: the body is not JSON.')
    }
    // A batch would let one request run any number of tool calls under one
    // time limit. MCP removed JSON-RPC batching in its 2025-06-18 revision.
    // Agents are rate limited by the Store API, per call their tools make.
    if (Array.isArray(message)) {
      return rpcError(
        400,
        -32_600,
        'Batches are not supported on this endpoint. Send one JSON-RPC request at a time.',
      )
    }

    const key = await checkKey(callerAddress, deadline)
    if (!key.ok) return key.response()

    let signature: SignatureCheck
    try {
      signature = await untilAborted(
        checkSignature({
          request,
          body: bytes,
          message,
          callerAddress,
          storefrontUrl: key.store.storefront_url,
        }),
        deadline,
      )
    } catch (error) {
      if (!deadline.aborted) throw error
      return apiError(504, 'gateway_timeout', "The agent's signature could not be checked in time.")
    }
    if (signature.refusal) return signature.refusal
    const { verifiedProfile } = signature

    let rateLimited: SpreeError | undefined
    let keyRefused: SpreeError | undefined
    // Once a cart is saved the tool's own answer has to arrive: it holds a new
    // cart's only id, or the parcels' new ones.
    let cartSaved = false
    const storeFor = (profileUrl: string | undefined) =>
      bindStore(client, {
        buyerIp: callerAddress,
        channel,
        agent: {
          userAgent: request.headers.get('user-agent'),
          profileUrl,
          verified: verifiedProfile !== undefined,
        },
        timeoutMs: STORE_API_TIMEOUT_MS,
        deadline,
        followUpDeadline,
        onCartSaved: () => {
          cartSaved = true
        },
        onRateLimited: (error) => {
          rateLimited ??= error
        },
        onKeyRefused: (error) => {
          // At once, not when the tool is done: other requests must stop
          // trusting the key while this one is still running.
          if (!keyRefused) {
            checkKey.forget()
            forgetProfile(client)
          }
          keyRefused ??= error
        },
      })
    const callFor = (meta?: Json) => {
      const profileUrl = verifiedProfile ?? agentProfile(meta)
      return {
        store: storeFor(profileUrl),
        agentProfile: async () => {
          if (!profileUrl) return undefined
          // A slow profile must not cost the agent the answer about its cart.
          const inTime = AbortSignal.any([deadline, followUpDeadline])
          return untilAborted(agentProfiles.read(profileUrl, callerAddress), inTime).catch(
            () => null,
          )
        },
      }
    }
    const forwarded = protocolRequest(request, body)
    const { name, storefront_url: storefrontUrl } = key.store
    const link = (option: 'checkoutPath' | 'orderPath', cart: CartCredentials) => {
      try {
        return storefrontLink(storefrontUrl, option, options[option], cart)
      } catch (error) {
        // The host's mistake, for its log. The agent still gets its answer: a
        // cart just created is lost to it without the id.
        console.error(`@spree/mcp: ${option} failed, so agents get no link from it`, error)
        return null
      }
    }
    const links: StorefrontLinks = {
      checkoutUrl: (cart) => link('checkoutPath', cart),
      orderUrl: (cart) => link('orderPath', cart),
      policyUrl: (slug) => policyLink(storefrontUrl, slug),
    }
    const server = () => buildServer(callFor, name, tools, context, deadline, links)
    let response: Response
    try {
      // A custom tool may never settle, or ignore its signal.
      response = await untilAborted(
        (await isLegacyRequest(forwarded, message))
          ? serveLegacy(server(), forwarded, message)
          : serveModern(server, forwarded, message),
        deadline,
      )
    } catch (error) {
      if (!deadline.aborted) throw error
      return apiError(504, 'gateway_timeout', NO_ANSWER)
    }
    if (keyRefused) {
      logKeyRefused(keyRefused)
      if (!cartSaved) return apiError(502, 'bad_gateway', KEY_REFUSED)
    }
    return rateLimited && !cartSaved ? rateLimitedResponse(rateLimited) : response
  }
}

/** Throws unless the client was created with `retry: false`. */
export function assertNoRetries(client: Client): void {
  if (client.retryEnabled === undefined) {
    throw new TypeError(
      '@spree/mcp needs @spree/sdk 6.2 or later, whose client reports whether it retries. Upgrade @spree/sdk.',
    )
  }
  if (client.retryEnabled !== false) {
    throw new TypeError(
      '@spree/mcp needs a Store API client created with `retry: false`: a tool makes a fixed number of ' +
        "calls, and a Store API 429 goes back to the agent with its Retry-After. Create one for the storefront's " +
        'server with createClient({ baseUrl, publishableKey, retry: false }).',
    )
  }
}

function logKeyRefused(error: SpreeError): void {
  console.error(
    `@spree/mcp: the Store API refused the storefront's publishable key (${error.code}), so agents ` +
      'are refused. Check that the key exists, is not revoked and belongs to this store.',
  )
}

/** The promise's result, or a rejection with the signal's reason once it aborts, whichever comes first. */
function untilAborted<T>(promise: Promise<T>, signal: AbortSignal): Promise<T> {
  if (signal.aborted) {
    promise.catch(() => {})
    return Promise.reject(signal.reason)
  }
  return new Promise((resolve, reject) => {
    const onAbort = () => reject(signal.reason)
    signal.addEventListener('abort', onAbort, { once: true })
    promise.then(resolve, reject).finally(() => signal.removeEventListener('abort', onAbort))
  })
}

// Every answer is one JSON body, never a stream: a tool answers with one
// result, and a Store API 429 met along the way replaces the whole answer.
let modernHandler: McpHttpHandler | undefined
const modernServers = new WeakMap<Request, () => Server>()

/** A request in the 2026-07-28 protocol revision. */
async function serveModern(server: () => Server, request: Request, message: unknown) {
  modernHandler ??= createMcpHandler(
    ({ requestInfo }) => {
      const build = requestInfo && modernServers.get(requestInfo)
      if (!build) throw new Error('@spree/mcp: no server for this request')
      return build()
    },
    // The warning is about notifications sent during a call, which these tools never send.
    { legacy: 'reject', responseMode: 'json', maxRequestBodySize: MAX_BODY_BYTES, logger: {} },
  )
  modernServers.set(request, server)
  return modernHandler.fetch(request, { parsedBody: message })
}

/** A request in a 2025 protocol revision, which most clients still send, served statelessly. */
async function serveLegacy(server: Server, request: Request, message: unknown) {
  const transport = new WebStandardStreamableHTTPServerTransport({
    sessionIdGenerator: undefined,
    enableJsonResponse: true,
    maxRequestBodySize: MAX_BODY_BYTES,
  })
  await server.connect(transport)
  try {
    return await transport.handleRequest(request, { parsedBody: message })
  } finally {
    await transport.close().catch(() => {})
    await server.close().catch(() => {})
  }
}

/**
 * Whether the package's own key works, from its read of the store record,
 * cached for a short time. A refused key, or one the record does not report
 * as server-side, is never shown to the agent: it cannot fix either, and a
 * chat app reads a bare 401 as "sign in". The host's log says what to do.
 */
function keyChecker(
  client: Client,
  channel: string | undefined,
): ((buyerIp: string, deadline: AbortSignal) => Promise<KeyCheck>) & { forget(): void } {
  let cached: { check: KeyCheck; until: number } | undefined
  let pending: Promise<KeyCheck> | undefined
  let pendingFor: string | undefined
  // Raised by forget, so a read already in flight cannot cache its answer afterwards.
  let generation = 0

  const read = async (buyerIp: string): Promise<KeyCheck> => {
    try {
      const store = await client.store.get({
        channel,
        buyerIp,
        signal: AbortSignal.timeout(STORE_API_TIMEOUT_MS),
      })
      if (store.server_side_key === true) return { ok: true, store }

      console.error(
        "@spree/mcp: the storefront's publishable key is not a server-side one, so agents are refused. " +
          "Create a new server-side publishable key for the storefront's server in the dashboard. Never turn on " +
          'server-side for a key that was ever public, such as one in a browser bundle or an app.',
      )
      forgetProfile(client)
      return { ok: false, response: () => apiError(502, 'bad_gateway', KEY_REFUSED), cache: true }
    } catch (caught) {
      if (isSpreeError(caught) && caught.status === 429) {
        return {
          ok: false,
          response: () => rateLimitedResponse(caught),
          cache: false,
          rateLimited: true,
        }
      }
      if (isKeyRefusal(caught)) {
        forgetProfile(client)
        logKeyRefused(caught)
        return { ok: false, response: () => apiError(502, 'bad_gateway', KEY_REFUSED), cache: true }
      }
      return { ok: false, response: () => apiError(502, 'bad_gateway', NO_ANSWER), cache: false }
    }
  }

  // Made for whichever agent's request finds the cache empty, so it counts
  // against that agent. A request out of time stops waiting; the read goes on
  // for the others sharing it.
  const check = async (buyerIp: string, deadline: AbortSignal): Promise<KeyCheck> => {
    if (cached && cached.until > Date.now()) return cached.check

    if (!pending) {
      pendingFor = buyerIp
      const started = read(buyerIp).finally(() => {
        if (pending === started) pending = undefined
      })
      pending = started
    }
    const shared = pending
    const readFor = pendingFor
    const readGeneration = generation
    try {
      let result = await untilAborted(shared, deadline)
      // A 429 is the other agent's limit, not this one's: read with this agent's address.
      if (readFor !== buyerIp && !result.ok && result.rateLimited)
        result = await untilAborted(read(buyerIp), deadline)
      if (readGeneration !== generation) return result
      // A refusal also closes every older check still in flight, so a late "key works" cannot replace it.
      if (!result.ok && result.cache) generation += 1
      if (result.ok || result.cache)
        cached = { check: result, until: Date.now() + KEY_CHECK_TTL_MS }
      return result
    } catch {
      return {
        ok: false,
        response: () => apiError(504, 'gateway_timeout', NO_ANSWER),
        cache: false,
      }
    }
  }
  return Object.assign(check, {
    forget: () => {
      cached = undefined
      pending = undefined
      generation += 1
    },
  })
}

export const TOO_LARGE = Symbol('too large')
export const TIMED_OUT = Symbol('timed out')

/** The body as it arrived. Reading stops past the limit, or when the request runs out of time. */
export async function readBody(
  request: Request,
  limit: number,
  deadline: AbortSignal,
): Promise<Uint8Array | typeof TOO_LARGE | typeof TIMED_OUT> {
  const stated = Number(request.headers.get('content-length'))
  if (Number.isFinite(stated) && stated > limit) return TOO_LARGE
  if (!request.body) return new Uint8Array()

  const reader = request.body.getReader()
  const chunks: Uint8Array[] = []
  let size = 0
  try {
    for (;;) {
      const { done, value } = await untilAborted(reader.read(), deadline)
      if (done) break
      size += value.byteLength
      if (size > limit) {
        reader.cancel().catch(() => {})
        return TOO_LARGE
      }
      chunks.push(value)
    }
  } catch (error) {
    // Not awaited: a stream's cleanup may never settle, and the answer is already known.
    reader.cancel().catch(() => {})
    if (deadline.aborted) return TIMED_OUT
    throw error
  }
  return Buffer.concat(chunks)
}

/**
 * The request the protocol library reads: the agent's body with only the
 * headers the protocol needs. Nothing else the agent sent travels on.
 */
function protocolRequest(request: Request, body: string): Request {
  const headers = new Headers({
    'content-type': 'application/json',
    accept: 'application/json, text/event-stream',
  })
  // The protocol's own headers (Mcp-Protocol-Version, Mcp-Method, Mcp-Name),
  // which it checks against the body. None of them reaches the Store API.
  for (const [name, value] of request.headers) {
    if (name.startsWith('mcp-')) headers.set(name, value)
  }

  return new Request(request.url, { method: 'POST', headers, body })
}

/** A Store API 429, with its Retry-After and rate limit headers, so the agent waits as long as the API asks. */
export function rateLimitedResponse(error: SpreeError): Response {
  const headers = new Headers({ 'content-type': 'application/json' })
  for (const [name, value] of error.headers ?? []) {
    if (name === 'retry-after' || name.startsWith('x-ratelimit-')) headers.set(name, value)
  }
  return new Response(JSON.stringify({ error: { code: error.code, message: error.message } }), {
    status: 429,
    headers,
  })
}

export function apiError(status: number, code: string, message: string): Response {
  return Response.json({ error: { code, message } }, { status })
}

function rpcError(status: number, code: number, message: string): Response {
  return Response.json({ jsonrpc: '2.0', id: null, error: { code, message } }, { status })
}
