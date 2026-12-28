/** The cart a storefront link opens, or the order it became: the cart's prefixed id and its token. */
export interface CartCredentials {
  id: string
  token: string
}

/** Builds the path of the storefront page that hands an agent's cart to the buyer. */
export type CheckoutPath = (cart: CartCredentials) => string

/** Builds the path of the storefront page that shows the order an agent's cart became. */
export type OrderPath = (cart: CartCredentials) => string

const LOOPBACK_HOSTS = new Set(['localhost', '127.0.0.1', '[::1]', '0.0.0.0'])

/**
 * A link to one of the host's pages for a cart: the store's storefront URL
 * setting followed by the path the host's option returns. Null when
 * either is missing, or when the setting is plain http outside a loopback
 * host, since the link carries the cart's token. Never the address the
 * request arrived on, which behind a proxy may be an internal one.
 */
export function storefrontLink(
  storefrontUrl: string | null | undefined,
  option: 'checkoutPath' | 'orderPath',
  pathFor: CheckoutPath | OrderPath | undefined,
  cart: CartCredentials,
): string | null {
  if (!storefrontUrl || !pathFor) return null
  const base = secureOrigin(storefrontUrl)
  if (!base) return null

  const path = pathFor(cart)
  if (typeof path !== 'string' || !path.startsWith('/') || path.startsWith('//')) {
    throw new TypeError(`@spree/mcp: ${option} must return a path that starts with a single "/".`)
  }
  const link = new URL(path, base)
  // A backslash or an encoded host could still name another site.
  return link.origin === base.origin ? link.href : null
}

/** The page of one of the store's policies, under the same rules as `storefrontLink`. */
export function policyLink(storefrontUrl: string | null | undefined, slug: string): string | null {
  const base = storefrontUrl ? secureOrigin(storefrontUrl) : null
  return base && new URL(`/policies/${encodeURIComponent(slug)}`, base).href
}

function secureOrigin(address: string): URL | null {
  let url: URL
  try {
    url = new URL(address)
  } catch {
    return null
  }
  if (url.protocol === 'https:') return url
  return url.protocol === 'http:' && LOOPBACK_HOSTS.has(url.hostname) ? url : null
}
