import { fromMinorUnits, multiplyMoney, toMinorUnits } from '@spree/core'
import type { Json } from '../json'
import { compact, isObject } from '../json'
import type { CartCredentials } from './storefront-link'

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
  cart: { name: 'dev.ucp.shopping.cart', spec: 'shopping/cart', schema: 'shopping/cart.json' },
  checkout: {
    name: 'dev.ucp.shopping.checkout',
    spec: 'shopping/checkout',
    schema: 'shopping/checkout.json',
  },
  order: { name: 'dev.ucp.shopping.order', spec: 'shopping/order', schema: 'shopping/order.json' },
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
    // A checkout must say how it can be paid, and nothing is paid here yet.
    ...(capability === 'checkout' ? { payment_handlers: {} } : {}),
  }
}

/**
 * The agent's profile address from a request's `meta`, or undefined unless it
 * is an https one. Written as the URL parser writes it, so it is safe in a
 * header.
 */
export function agentProfile(meta: Json | undefined): string | undefined {
  const agent = meta?.['ucp-agent']
  const address = isObject(agent) ? agent.profile : undefined
  if (typeof address !== 'string') return undefined
  try {
    const url = new URL(address)
    return url.protocol === 'https:' && !url.username && !url.password ? url.href : undefined
  } catch {
    return undefined
  }
}

/**
 * The id an agent holds for a cart, its checkout and its order: the cart's
 * prefixed id and its secret token. Built only from a cart the agent just
 * created or an id it already sent, never from a token a later answer
 * carries, which after a handoff would be the buyer's.
 */
export function cartId({ id, token }: CartCredentials): string {
  return `${id}.${token}`
}

/** The cart an agent's id names. Null for anything else, a prefixed id alone included. */
export function parseCartId(value: unknown): CartCredentials | null {
  const match =
    typeof value === 'string' ? /^(cart_[A-Za-z0-9]{1,64})\.([\w-]{1,255})$/.exec(value) : null
  return match ? { id: match[1], token: match[2] } : null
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

interface CartDetails {
  id: string
  /** Where the buyer goes on, when the store has such a page. */
  continueUrl?: string | null
  messages?: UcpMessage[]
}

/** @param json - a Store API cart */
export function cart(json: Json, { id, continueUrl, messages = [] }: CartDetails) {
  return compact({
    ucp: envelope('cart'),
    ...contents(json, id),
    messages: presentList([...messages, ...warnings(json)]),
    continue_url: continueUrl,
  })
}

/**
 * A Store API cart as its checkout. The buyer's details, delivery and payment
 * are entered on the store's own checkout for now, so one with items in it is
 * handed to the buyer.
 */
export function checkout(json: Json, { id, continueUrl, messages = [] }: CartDetails) {
  const next = nextStep(json, continueUrl)
  return checkoutObject(json, id, next.status, {
    messages: presentList([next.message, ...messages, ...warnings(json)]),
    continue_url: continueUrl,
  })
}

/** The answer to a cancellation: the checkout as it was. Its link opens nothing any more. */
export function canceledCheckout(json: Json, id: string) {
  return checkoutObject(json, id, 'canceled', { messages: presentList(warnings(json)) })
}

interface OrderDetails {
  id: string
  /** Where the order is shown, when the store has such a page. */
  permalinkUrl?: string | null
}

/** @param json - what the cart became: a Store API order, or an order group */
export function completedCheckout(json: Json, { id, permalinkUrl }: OrderDetails) {
  return checkoutObject(json, id, 'completed', {
    order: compact({ id, label: present(json.number), permalink_url: permalinkUrl }),
  })
}

/** A checkout the store is still placing. The specification allows no `order` in it. */
export function completingCheckout(json: Json, id: string) {
  return checkoutObject(json, id, 'complete_in_progress', {})
}

/**
 * Whether every order of a purchase is placed. A checkout divided between
 * sellers places them one after another, and one still waiting has no
 * `completed_at`.
 */
export function isPlaced(json: Json): boolean {
  return purchases(json).every((purchase) => present(purchase.completed_at) !== undefined)
}

type CheckoutStatus =
  | 'incomplete'
  | 'requires_escalation'
  | 'complete_in_progress'
  | 'completed'
  | 'canceled'

function checkoutObject(json: Json, id: string, status: CheckoutStatus, rest: Json) {
  return compact({
    ucp: envelope('checkout'),
    ...contents(json, id),
    status,
    links: [],
    ...rest,
  })
}

function nextStep(
  json: Json,
  continueUrl: string | null | undefined,
): { status: CheckoutStatus; message: UcpMessage } {
  if (list(json.items).length === 0) {
    return {
      status: 'incomplete',
      message: {
        type: 'error',
        code: 'empty_cart',
        content: 'The checkout has no items. Add line_items with update_checkout.',
        severity: 'recoverable',
        path: '$.line_items',
      },
    }
  }
  // Escalating promises a page to send the buyer to, and this store has none.
  if (!continueUrl) {
    return {
      status: 'incomplete',
      message: {
        type: 'error',
        code: 'checkout_unavailable',
        content:
          'The buyer cannot finish here: this store takes no payment through agents and has no web checkout to send them to.',
        severity: 'unrecoverable',
      },
    }
  }
  return {
    status: 'requires_escalation',
    message: {
      type: 'error',
      code: 'buyer_handoff',
      content:
        "The buyer enters their details, chooses delivery and pays on the store's own checkout. Give them continue_url; the items are kept as they are.",
      severity: 'requires_buyer_input',
    },
  }
}

function contents(json: Json, id: string) {
  return {
    id,
    line_items: purchases(json).flatMap((purchase) =>
      list(purchase.items).map((line) => ({
        id: line.id,
        item: lineItem(line, json.currency),
        quantity: line.quantity,
        totals: lineTotals(line, json.currency),
      })),
    ),
    currency: json.currency,
    totals: totals(json),
  }
}

/**
 * What a completed checkout became, and how much of it has been sent. It says
 * nothing about the buyer or where a parcel goes: they entered that on the
 * store's checkout, not in the agent.
 *
 * @param json - a Store API order, or the group a checkout was divided into
 */
export function order(json: Json, { id, permalinkUrl }: OrderDetails) {
  return compact({
    ucp: envelope('order'),
    id,
    label: present(json.number),
    checkout_id: id,
    permalink_url: permalinkUrl,
    line_items: purchases(json).flatMap(orderLines),
    fulfillment: { events: purchases(json).flatMap(fulfillmentEvents) },
    currency: json.currency,
    totals: totals(json),
  })
}

/** The orders of a group, one per seller, or the one cart or order itself. */
function purchases(json: Json): Json[] {
  return Array.isArray(json.orders) ? list(json.orders) : [json]
}

const SENT: readonly unknown[] = ['fulfilled', 'delivered']

function orderLines(purchase: Json) {
  const canceled = purchase.fulfillment_status === 'canceled'
  const sent = new Map<unknown, number>()
  for (const fulfillment of list(purchase.fulfillments)) {
    if (!SENT.includes(fulfillment.status)) continue
    for (const item of list(fulfillment.items)) {
      sent.set(item.item_id, (sent.get(item.item_id) ?? 0) + wholeNumber(item.quantity))
    }
  }

  return list(purchase.items).map((line) => {
    // The Store API reports the quantity after staff edits, so `original` is left out.
    const total = canceled ? 0 : wholeNumber(line.quantity)
    const fulfilled = Math.min(sent.get(line.id) ?? 0, total)
    return {
      id: line.id,
      item: lineItem(line, purchase.currency),
      quantity: { total, fulfilled },
      totals: lineTotals(line, purchase.currency),
      status: lineStatus(total, fulfilled),
    }
  })
}

/** Derived as the specification defines it. */
function lineStatus(total: number, fulfilled: number) {
  if (total === 0) return 'removed'
  if (fulfilled === total) return 'fulfilled'
  return fulfilled > 0 ? 'partial' : 'processing'
}

/** Spree records when a parcel left and when it arrived, not every scan between. */
function fulfillmentEvents(purchase: Json) {
  return list(purchase.fulfillments).flatMap((fulfillment) => {
    const event = (id: string, type: string, time: unknown) => {
      const occurredAt = timestamp(time)
      if (!occurredAt) return []
      return [
        compact({
          id,
          type,
          occurred_at: occurredAt,
          line_items: list(fulfillment.items).map((item) => ({
            id: item.item_id,
            quantity: wholeNumber(item.quantity),
          })),
          tracking_number: present(fulfillment.tracking),
          tracking_url: present(fulfillment.tracking_url),
        }),
      ]
    }
    // A download or a pickup is handed over, not shipped.
    const left = fulfillment.fulfillment_type === 'shipping' ? 'shipped' : 'fulfilled'
    return [
      ...event(`${fulfillment.id}`, left, fulfillment.fulfilled_at),
      ...event(`${fulfillment.id}-delivered`, 'delivered', fulfillment.delivered_at),
    ]
  })
}

function lineItem(line: Json, currency: unknown) {
  return compact({
    id: line.variant_id,
    title: [line.name, present(line.options_text)].filter((part) => part != null).join(' — '),
    price: minor(line.price, currency),
    image_url: present(line.thumbnail_url),
  })
}

function lineTotals(line: Json, currency: unknown) {
  // Multiplied before rounding: a unit price may have more decimals than the currency.
  const subtotal =
    minor(line.price, currency) === undefined
      ? undefined
      : multiplyMoney(line.price as string, wholeNumber(line.quantity))
  return totalRows([
    ['subtotal', minor(subtotal, currency)],
    ['total', minor(line.total, currency)],
  ])
}

/** One subtotal and one total, and the rest when they apply. A discount is negative. */
function totals(json: Json) {
  const { currency } = json
  // Discounts staff gave on a placed order, which discount_total leaves out.
  const manual = purchases(json)
    .flatMap((purchase) => list(purchase.manual_discounts))
    .reduce((sum, discount) => sum + (minor(discount.amount, currency) ?? 0), 0)
  const promotions = minor(json.discount_total, currency)

  return totalRows([
    ['subtotal', minor(json.item_total, currency)],
    ['discount', promotions === undefined && manual === 0 ? undefined : (promotions ?? 0) + manual],
    ['fulfillment', minor(json.delivery_total, currency)],
    // Tax the prices already include is in the subtotal.
    ['tax', minor(json.additional_tax_total, currency)],
    ['fee', minor(json.fee_total, currency)],
    ['total', minor(json.total, currency)],
  ])
}

function totalRows(rows: Array<[type: string, amount: number | undefined]>) {
  return rows.flatMap(([type, amount]) => {
    if (amount === undefined) return []
    if (amount === 0 && type !== 'subtotal' && type !== 'total') return []
    return [{ type, amount }]
  })
}

/** What the Store API says changed in a cart, such as a line that sold out, with the line it is about. */
function warnings(json: Json): UcpMessage[] {
  const lines = list(json.items)
  return list(json.warnings).map((warning) => {
    const index = lines.findIndex((line) =>
      warning.line_item_id
        ? line.id === warning.line_item_id
        : warning.variant_id !== undefined && line.variant_id === warning.variant_id,
    )
    return compact({
      type: 'warning',
      code: warning.code,
      content: warning.message,
      path: index < 0 ? undefined : `$.line_items[${index}]`,
    }) as unknown as UcpMessage
  })
}

function wholeNumber(value: unknown): number {
  return Number.isInteger(value) ? (value as number) : 0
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
