/**
 * Names from the Spree 4 and 5 SDK (`@spree/storefront-api-v2-sdk`) and API v2
 * that this SDK never took. Older tutorials and coding agents still pass them,
 * and without help they are dropped or sent as a filter the API ignores. Each
 * one is typed `never` where it used to go, and warns once when it is passed
 * anyway, as untyped JavaScript or a cast lets it be.
 */
const REMOVED_LIST_PARAMS: Record<string, string> = {
  per_page: 'Use `limit`.',
  include: "Use `expand`, an array of association names: `expand: ['variants', 'media']`.",
  includes: "Use `expand`, an array of association names: `expand: ['variants', 'media']`.",
}

const REMOVED_REQUEST_OPTIONS: Record<string, string> = {
  orderToken: 'The guest cart token is `spreeToken`.',
  bearerToken: 'The customer or admin JWT is `token`.',
}

const warned = new Set<string>()

function warnOnce(kind: string, name: string, replacement: string): void {
  const key = `${kind}:${name}`
  if (warned.has(key)) return
  warned.add(key)

  console.warn(
    `[Spree SDK] \`${name}\` is not a ${kind} in Spree 6. ${replacement} ` +
      'See https://spreecommerce.org/docs/api-reference/store-api/migrating-from-storefront-api-v2',
  )
}

/** Warns once for each list param in `params` that Spree 6 replaced. */
export function warnOnRemovedListParams(params: object): void {
  for (const name of Object.keys(params)) {
    const replacement = Object.hasOwn(REMOVED_LIST_PARAMS, name) && REMOVED_LIST_PARAMS[name]
    if (replacement && (params as Record<string, unknown>)[name] !== undefined) {
      warnOnce('list param', name, replacement)
    }
  }
}

/** Warns once for each request option in `options` that Spree 6 replaced. */
export function warnOnRemovedRequestOptions(options: object): void {
  for (const name of Object.keys(options)) {
    const replacement =
      Object.hasOwn(REMOVED_REQUEST_OPTIONS, name) && REMOVED_REQUEST_OPTIONS[name]
    if (replacement && (options as Record<string, unknown>)[name] !== undefined) {
      warnOnce('request option', name, replacement)
    }
  }
}

/** Test seam: forget which names have already warned. */
export function resetRemovedNameWarnings(): void {
  warned.clear()
}
