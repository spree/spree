import type { Client, RequestOptions } from '@spree/sdk'
import { SpreeError } from '@spree/sdk'
import type { CartCredentials } from './storefront-link'
import { isKeyRefusal, isSpreeError } from './tools/tool'

/** What a tool asks for in the shopper's language and market. */
export interface Localization {
  locale?: string
  country?: string
  currency?: string
}

type ProductListParams = NonNullable<Parameters<Client['products']['list']>[0]>
type ProductFiltersParams = NonNullable<Parameters<Client['products']['filters']>[0]>
type CategoryListParams = NonNullable<Parameters<Client['categories']['list']>[0]>
type CollectionListParams = NonNullable<Parameters<Client['collections']['list']>[0]>
type DeliveryMethodListParams = NonNullable<Parameters<Client['deliveryMethods']['list']>[0]>
type CreateCartParams = NonNullable<Parameters<Client['carts']['create']>[0]>
type UpdateCartParams = Parameters<Client['carts']['update']>[1]
type CreatePaymentSessionParams = Parameters<Client['carts']['paymentSessions']['create']>[1]
type ReadParams = { expand?: string[] }
type PageParams = { page?: number; limit?: number }

/**
 * The Store API operations a tool may call, and nothing else: the code is the
 * list of what an agent can reach. In Spree 7 the server passes an in-process
 * implementation of the same interface.
 */
export interface StoreOperations {
  products: {
    list(
      params: ProductListParams,
      localization?: Localization,
    ): ReturnType<Client['products']['list']>
    get(
      id: string,
      params?: ReadParams,
      localization?: Localization,
    ): ReturnType<Client['products']['get']>
    filters(
      params: ProductFiltersParams,
      localization?: Localization,
    ): ReturnType<Client['products']['filters']>
  }
  categories: {
    list(
      params: CategoryListParams,
      localization?: Localization,
    ): ReturnType<Client['categories']['list']>
    get(
      id: string,
      params?: ReadParams,
      localization?: Localization,
    ): ReturnType<Client['categories']['get']>
  }
  collections: {
    list(
      params: CollectionListParams,
      localization?: Localization,
    ): ReturnType<Client['collections']['list']>
    get(id: string, localization?: Localization): ReturnType<Client['collections']['get']>
  }
  store: {
    get(localization?: Localization): ReturnType<Client['store']['get']>
  }
  policies: {
    list(params: PageParams, localization?: Localization): ReturnType<Client['policies']['list']>
    get(id: string, localization?: Localization): ReturnType<Client['policies']['get']>
  }
  markets: {
    list(localization?: Localization): ReturnType<Client['markets']['list']>
    resolve(country: string, localization?: Localization): ReturnType<Client['markets']['resolve']>
  }
  deliveryMethods: {
    list(
      params: DeliveryMethodListParams,
      localization?: Localization,
    ): ReturnType<Client['deliveryMethods']['list']>
  }
  /** A cart is reached only with its secret token, never by its id alone. */
  carts: {
    /** Records the agent behind the request on the cart. */
    create(
      params: CreateCartParams,
      localization?: Localization,
    ): ReturnType<Client['carts']['create']>
    get(cart: CartCredentials, localization?: Localization): ReturnType<Client['carts']['get']>
    update(
      cart: CartCredentials,
      params: UpdateCartParams,
      localization?: Localization,
    ): ReturnType<Client['carts']['update']>
    delete(cart: CartCredentials): ReturnType<Client['carts']['delete']>
    /**
     * Places the order. Safe to repeat without a key; with one, the first
     * answer is read back for a day, even a refusal that no longer holds.
     */
    complete(
      cart: CartCredentials,
      idempotencyKey?: string,
    ): ReturnType<Client['carts']['complete']>
    paymentSessions: {
      /** May charge the shopper, so it takes a key: a repeated call never pays twice. */
      create(
        cart: CartCredentials,
        params: CreatePaymentSessionParams,
        idempotencyKey: string,
      ): ReturnType<Client['carts']['paymentSessions']['create']>
      /** Reads the payment's outcome from its provider. Safe to repeat, as `carts.complete` is. */
      complete(
        cart: CartCredentials,
        sessionId: string,
        idempotencyKey?: string,
      ): ReturnType<Client['carts']['paymentSessions']['complete']>
    }
  }
  orders: {
    /** The purchase a cart became: one order, or the group a cart of several sellers divided into. */
    getByCart(
      cart: CartCredentials,
      localization?: Localization,
    ): ReturnType<Client['orders']['get']>
  }
}

/** Who created a cart, as the store records it. */
export interface AgentFacts {
  /** The agent's own User-Agent, as it arrived. */
  userAgent?: string | null
  /** The agent's UCP profile address, when it sent a usable one. */
  profileUrl?: string
  /** Whether this very call was signed with a key from that profile. */
  verified?: boolean
}

export interface BindOptions {
  /** The agent's address, sent as X-Spree-Buyer-IP on every call. */
  buyerIp: string
  /** The storefront's guest channel, when it names one. */
  channel?: string
  /** The agent behind the request, recorded on the carts it creates. */
  agent?: AgentFacts
  /** How long one call may take before it is given up. */
  timeoutMs: number
  /** Ends every call still running when the agent's request is over its whole time limit. */
  deadline?: AbortSignal
  /**
   * Ends the calls made after a cart was saved, before `deadline`: what they
   * add is worth less than the answer that names the cart.
   */
  followUpDeadline?: AbortSignal
  /** Told once a cart was created, changed or paid. */
  onCartSaved?: () => void
  /** Told of a Store API 429, which goes back to the agent with its Retry-After. */
  onRateLimited: (error: SpreeError) => void
  /** Told when the Store API refuses the storefront's own key, which the agent cannot fix. */
  onKeyRefused: (error: SpreeError) => void
}

/**
 * The client's Store API methods, each call carrying the agent's address, the
 * storefront's channel and a time limit. No header the agent sent reaches a
 * call: the options are built here alone.
 */
export function bindStore(client: Client, options: BindOptions): StoreOperations {
  let cartSaved = false
  const request = (localization?: Localization): RequestOptions => ({
    locale: localization?.locale,
    country: localization?.country,
    // Blank rather than left out, which would send the client's own default
    // currency in place of the market's.
    currency: localization?.currency ?? '',
    channel: options.channel,
    buyerIp: options.buyerIp,
    signal: AbortSignal.any(
      [
        AbortSignal.timeout(options.timeoutMs),
        options.deadline,
        cartSaved ? options.followUpDeadline : undefined,
      ].filter((signal) => signal !== undefined),
    ),
  })

  const saving = async <T>(run: () => Promise<T>): Promise<T> => {
    const cart = await call(run)
    cartSaved = true
    options.onCartSaved?.()
    return cart
  }

  const call = async <T>(run: () => Promise<T>): Promise<T> => {
    try {
      return await run()
    } catch (caught) {
      if (isSpreeError(caught) && caught.status === 429) options.onRateLimited(caught)
      if (isKeyRefusal(caught)) options.onKeyRefused(caught)
      throw caught
    }
  }

  return {
    products: {
      list: (params, localization) =>
        call(() => client.products.list(params, request(localization))),
      get: (id, params, localization) =>
        call(() => client.products.get(segment(id), params, request(localization))),
      filters: (params, localization) =>
        call(() => client.products.filters(params, request(localization))),
    },
    categories: {
      list: (params, localization) =>
        call(() => client.categories.list(params, request(localization))),
      get: (id, params, localization) =>
        call(() => client.categories.get(segment(id), params, request(localization))),
    },
    collections: {
      list: (params, localization) =>
        call(() => client.collections.list(params, request(localization))),
      get: (id, localization) =>
        call(() => client.collections.get(segment(id), undefined, request(localization))),
    },
    store: {
      get: (localization) => call(() => client.store.get(request(localization))),
    },
    policies: {
      list: (params, localization) =>
        call(() => client.policies.list(params, request(localization))),
      get: (id, localization) =>
        call(() => client.policies.get(segment(id), request(localization))),
    },
    markets: {
      list: (localization) => call(() => client.markets.list(request(localization))),
      resolve: (country, localization) =>
        call(() => client.markets.resolve(country, request(localization))),
    },
    deliveryMethods: {
      list: (params, localization) =>
        call(() => client.deliveryMethods.list(params, request(localization))),
    },
    carts: {
      create: (params, localization) =>
        saving(() =>
          client.carts.create(params, {
            ...request(localization),
            headers: agentHeaders(options.agent),
          }),
        ),
      get: (cart, localization) =>
        call(() =>
          client.carts.get(
            segment(cart.id),
            {},
            { ...request(localization), spreeToken: cart.token },
          ),
        ),
      update: (cart, params, localization) =>
        saving(() =>
          client.carts.update(segment(cart.id), params, {
            ...request(localization),
            spreeToken: cart.token,
          }),
        ),
      delete: (cart) =>
        call(() => client.carts.delete(segment(cart.id), { ...request(), spreeToken: cart.token })),
      complete: (cart, idempotencyKey) =>
        saving(() =>
          client.carts.complete(segment(cart.id), {
            ...request(),
            spreeToken: cart.token,
            idempotencyKey,
          }),
        ),
      paymentSessions: {
        create: (cart, params, idempotencyKey) =>
          saving(() =>
            client.carts.paymentSessions.create(segment(cart.id), params, {
              ...request(),
              spreeToken: cart.token,
              idempotencyKey,
            }),
          ),
        complete: (cart, sessionId, idempotencyKey) =>
          saving(() =>
            client.carts.paymentSessions.complete(
              segment(cart.id),
              segment(sessionId),
              {},
              { ...request(), spreeToken: cart.token, idempotencyKey },
            ),
          ),
      },
    },
    orders: {
      getByCart: (cart, localization) =>
        call(() =>
          client.orders.get(
            segment(cart.id),
            {},
            { ...request(localization), spreeToken: cart.token },
          ),
        ),
    },
  }
}

/**
 * The agent's facts, which the Store API reads on `POST carts` from a
 * server-side key alone. An agent that names no user agent is still an
 * agent, so its cart says `unknown`.
 */
function agentHeaders(agent: AgentFacts = {}): Record<string, string> {
  return {
    'x-spree-agent-user-agent': agent.userAgent?.trim() || 'unknown',
    'x-spree-agent-verified': String(agent.verified === true),
    ...(agent.profileUrl ? { 'x-spree-agent-profile-url': agent.profileUrl } : {}),
  }
}

/**
 * An id the agent sent, as one path segment. A slash or a dot is escaped, so
 * a permalink such as "clothing/shirts" stays one segment, and an id that is
 * only dots, which a URL would read as a step up the path, finds nothing.
 */
export function segment(id: string): string {
  if (id.trim() === '' || /^\.+$/.test(id)) {
    throw new SpreeError(
      { error: { code: 'record_not_found', message: 'Pass the id to look up.' } },
      404,
    )
  }
  return encodeURIComponent(id).replace(/\./g, '%2E')
}
