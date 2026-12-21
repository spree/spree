/** The cart a checkout link opens: its prefixed id and its token. */
export interface CartCredentials {
  id: string
  token: string
}

/** Builds the path of the storefront page that hands an agent's cart to the buyer. */
export type CheckoutPath = (cart: CartCredentials) => string

const LOOPBACK_HOSTS = new Set(['localhost', '127.0.0.1', '[::1]', '0.0.0.0'])

/**
 * The link that opens a cart in the storefront's checkout: the store's
 * storefront URL setting followed by the host's `checkoutPath`. Null when
 * either is missing, or when the setting is plain http outside a loopback
 * host, since the link carries the cart's token. Never the address the
 * request arrived on, which behind a proxy may be an internal one.
 */
export function checkoutLink(
  storefrontUrl: string | null | undefined,
  checkoutPath: CheckoutPath | undefined,
  cart: CartCredentials,
): string | null {
  if (!storefrontUrl || !checkoutPath) return null
  const base = secureOrigin(storefrontUrl)
  if (!base) return null

  const path = checkoutPath(cart)
  if (typeof path !== 'string' || !path.startsWith('/') || path.startsWith('//')) {
    throw new TypeError(
      '@spree/mcp: checkoutPath must return a path that starts with a single "/".',
    )
  }
  const link = new URL(path, base)
  // A backslash or an encoded host could still name another site.
  return link.origin === base.origin ? link.href : null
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
