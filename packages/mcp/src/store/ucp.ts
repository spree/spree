import { fromMinorUnits, toMinorUnits } from '@spree/core'
import type { Json } from '../json'
import { compact, isObject } from '../json'

// Store API records reshaped into Universal Commerce Protocol objects, here
// and nowhere else. Every value comes from a Store API answer, so an agent
// sees what the storefront shows: the same prices and the same gating.
//
// UCP amounts are integers in the currency's minor units. The Store API's are
// decimal strings, converted here with @spree/core and never through a float.
//
// See https://ucp.dev/2026-08-25/specification/overview/

export const UCP_VERSION = '2026-08-25'
const SPEC = `https://ucp.dev/${UCP_VERSION}`

/** Each capability's name, where it is specified, and the schema its objects follow. */
export const CAPABILITIES = {
  catalog_search: {
    name: 'dev.ucp.shopping.catalog.search',
    spec: 'shopping/catalog/search',
    schema: 'shopping/catalog_search.json',
  },
  catalog_lookup: {
    name: 'dev.ucp.shopping.catalog.lookup',
    spec: 'shopping/catalog/lookup',
    schema: 'shopping/catalog_lookup.json',
  },
} as const

export type Capability = keyof typeof CAPABILITIES

export type Severity =
  | 'recoverable'
  | 'requires_buyer_input'
  | 'requires_buyer_review'
  | 'unrecoverable'

export interface UcpMessage {
  type: 'error' | 'info' | 'warning'
  code: string
  content: string
  severity?: Severity
  path?: string
}

/** The `ucp` block every answer carries. It names only the capability the operation belongs to. */
export function envelope(capability: Capability, status: 'success' | 'error' = 'success') {
  return {
    version: UCP_VERSION,
    status,
    capabilities: { [CAPABILITIES[capability].name]: [{ version: UCP_VERSION }] },
  }
}

/**
 * A refusal the agent reads and acts on. UCP answers these as a normal
 * result, not a protocol error, so the agent sees the reason.
 */
export function error(
  code: string,
  content: string,
  capability: Capability,
  options: { severity?: Severity; path?: string } = {},
) {
  const message: UcpMessage = compact({
    type: 'error',
    code,
    content,
    severity: options.severity ?? 'unrecoverable',
    path: options.path,
  }) as UcpMessage
  return { ucp: envelope(capability, 'error'), messages: [message] }
}

/** Whether an answer is a UCP error. */
export function isError(answer: unknown): boolean {
  return isObject(answer) && isObject(answer.ucp) && answer.ucp.status === 'error'
}

/**
 * The store's business profile, served at the storefront's `/.well-known/ucp`.
 * It lists the capabilities built so far. No payment handler is offered yet.
 *
 * @param endpoint - the absolute URL of the storefront's `/mcp`
 */
export function profile(endpoint: string) {
  return {
    ucp: {
      version: UCP_VERSION,
      services: {
        'dev.ucp.shopping': [
          {
            version: UCP_VERSION,
            spec: `${SPEC}/specification/overview/`,
            transport: 'mcp',
            endpoint,
            schema: `${SPEC}/services/shopping/mcp.openrpc.json`,
          },
        ],
      },
      capabilities: Object.fromEntries(
        Object.values(CAPABILITIES).map((capability) => [
          capability.name,
          [
            {
              version: UCP_VERSION,
              spec: `${SPEC}/specification/${capability.spec}`,
              schema: `${SPEC}/schemas/${capability.schema}`,
            },
          ],
        ]),
      ),
      payment_handlers: {},
    },
  }
}

export interface UcpPrice {
  amount: number
  currency: string
}

export interface UcpVariant {
  id: string
  sku?: string
  title: string
  description: { plain: string }
  price?: UcpPrice
  list_price?: UcpPrice
  availability: { available: boolean; status: string }
  options?: Array<{ name?: string; label?: string; id?: string }>
  media?: Array<{ type: 'image'; url: string }>
  inputs?: Array<{ id: string; match: 'exact' | 'featured' }>
}

/**
 * @param json - a Store API product, with its variants, default variant,
 *   option types, option values and categories expanded
 * @param variants - the UCP variants to list, when the caller narrowed or
 *   ordered them; every purchasable one otherwise
 */
export function product(json: Json, variants: UcpVariant[] = productVariants(json)) {
  const prices = variants.flatMap((variant) => (variant.price ? [variant.price] : []))
  const listPrices = variants.flatMap((variant) => (variant.list_price ? [variant.list_price] : []))

  return compact({
    id: json.id,
    handle: json.slug,
    title: json.name,
    description: description(json.description, json.description_html),
    url: present(json.storefront_url),
    // The id, which search_catalog's filters.categories takes back.
    categories: presentList(list(json.categories).map((category) => ({ value: category.id }))),
    price_range: range(prices),
    list_price_range: range(listPrices),
    media: image(json.thumbnail_url),
    options: options(json),
    variants,
    tags: presentList(Array.isArray(json.tags) ? json.tags : []),
    // The store's own field: when the product went on sale.
    published_at: timestamp(json.available_on),
  })
}

function timestamp(value: unknown): string | undefined {
  if (typeof value !== 'string' || value === '') return undefined
  const time = new Date(value)
  return Number.isNaN(time.getTime()) ? undefined : time.toISOString()
}

/**
 * What a cart can hold. A product with no option variants is bought as its
 * default variant, so that one stands in rather than leaving the agent a
 * product it cannot put in a cart. UCP features the first, so the one the
 * storefront leads with comes first: the buy box's, else the default.
 */
export function purchasableVariants(json: Json): Json[] {
  const own = list(json.variants)
  const variants =
    own.length > 0 ? own : isObject(json.default_variant) ? [json.default_variant] : []
  const lead = json.buy_box_variant_id ?? json.default_variant_id
  return [
    ...variants.filter((variant) => variant.id === lead),
    ...variants.filter((variant) => variant.id !== lead),
  ]
}

/** Every variant a cart can hold, as UCP variants. */
export function productVariants(json: Json): UcpVariant[] {
  return purchasableVariants(json).map((variant) => toVariant(variant, json))
}

function toVariant(json: Json, product: Json): UcpVariant {
  const optionsText = present(json.options_text)
  const name = typeof product.name === 'string' ? product.name : ''

  return compact({
    id: json.id,
    sku: present(json.sku),
    title: [product.name, optionsText].filter((part) => part != null).join(' — '),
    description: { plain: optionsText ?? name },
    price: price(json.price),
    list_price: listPrice(json),
    availability: { available: json.purchasable === true, status: availabilityStatus(json) },
    options: presentList(
      list(json.option_values).map((value) =>
        compact({
          name: value.option_type_label ?? value.option_type_name,
          label: value.label,
          id: value.id,
        }),
      ),
    ),
    media: image(json.thumbnail_url),
  }) as UcpVariant
}

/** A Store API decimal amount in minor units, or undefined when either part is missing. */
export function minor(amount: unknown, currency: unknown): number | undefined {
  if (
    typeof amount !== 'string' ||
    amount === '' ||
    typeof currency !== 'string' ||
    currency === ''
  ) {
    return undefined
  }
  return toMinorUnits(amount, currency) ?? undefined
}

/**
 * An amount the agent sent in minor units, as the decimal string the Store
 * API filters by. Undefined unless it is a whole, non-negative number of at
 * most 15 digits.
 */
export function major(units: unknown, currency: string): string | undefined {
  const text = typeof units === 'number' || typeof units === 'string' ? String(units) : ''
  if (!/^\d{1,15}$/.test(text)) return undefined

  return fromMinorUnits(text, currency) ?? undefined
}

function price(json: unknown): UcpPrice | undefined {
  if (!isObject(json)) return undefined
  const amount = minor(json.amount, json.currency)
  return amount === undefined ? undefined : { amount, currency: json.currency as string }
}

/**
 * The price to strike through: the merchant's compare-at price, else the
 * price before a price list lowered it. Only one above the price counts.
 */
function listPrice(variant: Json): UcpPrice | undefined {
  const current = price(variant.price)
  if (!current) return undefined
  const compareAt = isObject(variant.price)
    ? price({ amount: variant.price.compare_at_amount, currency: variant.price.currency })
    : undefined
  return [compareAt, price(variant.original_price)].find(
    (candidate) =>
      candidate !== undefined &&
      candidate.currency === current.currency &&
      candidate.amount > current.amount,
  )
}

function range(prices: UcpPrice[]) {
  if (prices.length === 0) return undefined

  let min = prices[0]
  let max = prices[0]
  for (const price of prices) {
    if (price.amount < min.amount) min = price
    if (price.amount > max.amount) max = price
  }
  return { min, max }
}

function description(plain: unknown, html: unknown) {
  return compact({ plain: typeof plain === 'string' ? plain : '', html: present(html) })
}

function image(url: unknown) {
  const address = present(url)
  return address ? [{ type: 'image' as const, url: address }] : undefined
}

function options(json: Json) {
  const values = list(json.option_values)

  return presentList(
    list(json.option_types).map((optionType) => ({
      name: optionType.label ?? optionType.name,
      values: values
        .filter((value) => value.option_type_id === optionType.id)
        .map((value) => ({ id: value.id, label: value.label })),
    })),
  )
}

function availabilityStatus(json: Json): string {
  if (json.in_stock) return 'in_stock'
  if (json.preorder) return 'preorder'
  if (json.backorderable) return 'backorder'
  return 'out_of_stock'
}

function list(value: unknown): Json[] {
  return Array.isArray(value) ? value.filter(isObject) : []
}

function present(value: unknown): string | undefined {
  return typeof value === 'string' && value.trim() !== '' ? value : undefined
}

function presentList<T>(values: T[]): T[] | undefined {
  return values.length > 0 ? values : undefined
}
