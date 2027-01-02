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
  discount: {
    name: 'dev.ucp.shopping.discount',
    spec: 'shopping/extensions/discount',
    schema: 'shopping/discount.json',
    extends: ['dev.ucp.shopping.cart', 'dev.ucp.shopping.checkout'],
  },
  fulfillment: {
    name: 'dev.ucp.shopping.fulfillment',
    spec: 'shopping/extensions/fulfillment',
    schema: 'shopping/fulfillment.json',
    extends: ['dev.ucp.shopping.checkout'],
  },
  order: { name: 'dev.ucp.shopping.order', spec: 'shopping/order', schema: 'shopping/order.json' },
} as const

export type Capability = Exclude<keyof typeof CAPABILITIES, 'discount' | 'fulfillment'>

/** The extensions whose fields a capability's answers carry. */
const EXTENSIONS: Partial<Record<Capability, Array<keyof typeof CAPABILITIES>>> = {
  cart: ['discount'],
  checkout: ['discount', 'fulfillment'],
}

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

/** Ways to pay, by handler name, as the `payment_handlers` of a profile or a checkout. */
export type PaymentHandlers = Record<string, Json[]>

/** The `ucp` block every answer carries. It names the capability the operation belongs to, and its extensions. */
export function envelope(
  capability: Capability,
  status: 'success' | 'error' = 'success',
  handlers: PaymentHandlers = {},
) {
  const active = [capability, ...(EXTENSIONS[capability] ?? [])]
  return {
    version: UCP_VERSION,
    status,
    capabilities: Object.fromEntries(
      active.map((name) => [CAPABILITIES[name].name, [{ version: UCP_VERSION }]]),
    ),
    // A checkout must say how it can be paid, even when it cannot be here.
    ...(capability === 'checkout' ? { payment_handlers: handlers } : {}),
  }
}

/**
 * The payment handlers an agent can pay with, from the payment methods the
 * Store API lists. Each is passed on as its payment provider declares it.
 *
 * @param agent - the agent's own profile, which leaves only the handlers and
 *   instruments it declares too: none when it declares no handler. Null for a
 *   profile that could not be read, which leaves none; undefined for an agent
 *   that named none.
 */
export function paymentHandlers(methods: unknown, agent?: Json | null): PaymentHandlers {
  if (agent === null) return {}
  const declared = isObject(agent?.ucp) ? agent.ucp.payment_handlers : undefined
  if (agent && !isObject(declared)) return {}

  const handlers: PaymentHandlers = {}
  for (const { name, instruments, ...rest } of offeredHandlers(methods)) {
    const known = isObject(declared) ? list(declared[String(name)]) : undefined
    const accepted = known ? commonInstruments(list(instruments), known) : list(instruments)
    if (!accepted) continue
    const entry = compact({ ...rest, available_instruments: presentList(accepted) })
    handlers[String(name)] = [...(handlers[String(name)] ?? []), entry]
  }
  return handlers
}

function offeredHandlers(methods: unknown): Json[] {
  return list(methods).flatMap((method) => list(method.agent_payment_handlers))
}

/** The instruments both sides take, or null for none. A list left out stands for every instrument. */
function commonInstruments(offered: Json[], known: Json[]): Json[] | null {
  if (known.length === 0) return null
  if (known.some((handler) => !Array.isArray(handler.available_instruments))) return offered
  const theirs = known.flatMap((handler) => list(handler.available_instruments))
  if (offered.length === 0) return theirs.length > 0 ? theirs : null
  const common = offered.filter(({ type }) => theirs.some((instrument) => instrument.type === type))
  return common.length > 0 ? common : null
}

/** The payment method behind a handler's id, on a Store API cart. */
export function handlerPaymentMethod(json: Json, handlerId: unknown): string | undefined {
  const method = list(json.payment_methods).find((candidate) =>
    list(candidate.agent_payment_handlers).some(({ id }) => id === handlerId),
  )
  return present(method?.id)
}

/** The handler with this id among those a checkout offers. */
export function findHandler(handlers: PaymentHandlers, id: unknown): Json | undefined {
  return Object.values(handlers)
    .flat()
    .find((handler) => handler.id === id)
}

/** Whether a handler takes an instrument of this type. One that lists none takes any. */
export function takesInstrument(handler: Json, type: unknown): boolean {
  const available = list(handler.available_instruments)
  return available.length === 0 || available.some((instrument) => instrument.type === type)
}

/** Whether a Store API cart has nothing left to pay, such as one a discount covers in full. */
export function owesNothing(json: Json): boolean {
  return minor(json.amount_due, json.currency) === 0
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
 * It lists the capabilities built so far.
 *
 * @param endpoint - the absolute URL of the storefront's `/mcp`
 * @param handlers - every way the store lets agents pay
 */
export function profile(endpoint: string, handlers: PaymentHandlers) {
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
              ...('extends' in capability ? { extends: capability.extends } : {}),
            },
          ],
        ]),
      ),
      payment_handlers: handlers,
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
  /** The discount codes the agent just sent. A refused one stays in the list, beside its warning. */
  codes?: string[]
  /** The store's policies, for a checkout. */
  links?: UcpLink[]
  /** How this agent can pay a checkout. */
  handlers?: PaymentHandlers
  /** False when the server offers no tool that places an order, so only the buyer can finish. */
  canComplete?: boolean
  /** Where an attempt to pay left the checkout, in place of what the cart alone says. */
  outcome?: NextStep
}

export interface NextStep {
  status: CheckoutStatus
  messages: UcpMessage[]
}

/** @param json - a Store API cart */
export function cart(json: Json, { id, continueUrl, messages = [], codes }: CartDetails) {
  const discounts = cartDiscounts(json, codes)
  return compact({
    ucp: envelope('cart'),
    ...contents(json, id),
    buyer: buyer(json),
    discounts,
    messages: presentList([...messages, ...warnings(json, discounts?.codes)]),
    continue_url: continueUrl,
  })
}

/** A Store API cart as its checkout. */
export function checkout(
  json: Json,
  {
    id,
    continueUrl,
    messages = [],
    codes,
    links,
    handlers = {},
    canComplete = true,
    outcome,
  }: CartDetails,
) {
  const fulfillment = checkoutFulfillment(json)
  const discounts = cartDiscounts(json, codes)
  const next = outcome ?? nextStep(json, fulfillment, continueUrl, handlers, canComplete)
  return checkoutObject(json, id, next.status, {
    ucp: envelope('checkout', 'success', handlers),
    buyer: buyer(json),
    fulfillment,
    discounts,
    links: links ?? [],
    messages: presentList([...next.messages, ...messages, ...warnings(json, discounts?.codes)]),
    continue_url: continueUrl,
  })
}

/** The answer to a cancellation: the checkout as it was. Its link opens nothing any more. */
export function canceledCheckout(json: Json, id: string) {
  const discounts = cartDiscounts(json)
  return checkoutObject(json, id, 'canceled', {
    buyer: buyer(json),
    fulfillment: checkoutFulfillment(json),
    discounts,
    messages: presentList(warnings(json, discounts?.codes)),
  })
}

export interface UcpLink {
  type: string
  url: string
  title?: string
}

/** Link types by the slugs a store gives the policies it starts with, and their usual variants. */
const LINK_TYPES: Record<string, string> = {
  'terms-and-conditions': 'terms_of_service',
  'return-policy': 'refund_policy',
  'returns-policy': 'refund_policy',
}

/**
 * The store's policies as links. One with no text yet is left out. A policy
 * the specification has no type for goes under its own name, which it allows.
 */
export function policyLinks(policies: Json[], urlFor: (slug: string) => string | null): UcpLink[] {
  return policies.flatMap((policy) => {
    const slug = present(policy.slug)
    const url = slug && present(policy.body) ? urlFor(slug) : null
    if (!slug || !url) return []
    const type = LINK_TYPES[slug] ?? slug.replace(/-/g, '_')
    return [compact({ type, url, title: present(policy.name) }) as unknown as UcpLink]
  })
}

/** Who the buyer is. Spree keeps their name and phone number with the shipping address. */
function buyer(json: Json) {
  const address = isObject(json.shipping_address) ? json.shipping_address : {}
  const known = compact({
    email: present(json.email),
    first_name: present(address.first_name),
    last_name: present(address.last_name),
    phone_number: present(address.phone),
  })
  return Object.keys(known).length > 0 ? known : undefined
}

/** The codes a Store API cart holds, with one that waits for the cart to qualify. */
export function heldCodes(json: Json): string[] {
  const codes = [...list(json.discounts).map(({ code }) => code), json.coupon_code]
  const held = codes.flatMap((code) => present(code) ?? [])
  return [...new Map(held.map((code) => [code.toLowerCase(), code])).values()]
}

function cartDiscounts(json: Json, sent?: string[]) {
  const codes = sent ?? heldCodes(json)
  const applied = list(json.discounts).flatMap((promotion) => {
    const amount = Math.abs(minor(promotion.amount, json.currency) ?? 0)
    const code = present(promotion.code)
    if (amount === 0) return []
    return [{ title: promotion.name, amount, ...(code ? { code } : { automatic: true }) }]
  })
  return codes.length > 0 || applied.length > 0 || sent ? { codes, applied } : undefined
}

/** What the Store API asks for only when something has to be delivered. */
const DELIVERY_REQUIREMENTS: readonly unknown[] = [
  'ship_address_required',
  'delivery_method_required',
  'delivery_unavailable',
]

/**
 * How the checkout is delivered: one shipping method to the cart's one
 * address, a group per parcel and an option per delivery rate. Undefined for
 * a cart with nothing to deliver.
 */
function checkoutFulfillment(json: Json) {
  const parcels = list(json.fulfillments).filter((parcel) => parcel.fulfillment_type !== 'digital')
  const address = isObject(json.shipping_address) ? json.shipping_address : undefined
  const needsDelivery = list(json.requirements).some(({ code }) =>
    DELIVERY_REQUIREMENTS.includes(code),
  )
  if (parcels.length === 0 && !needsDelivery) return undefined

  const groups = parcels.map((parcel) => {
    const options = deliveryOptions(parcel, json.currency)
    const selected = options.find((option) => option.id === parcel.selected_delivery_rate_id)
    return {
      id: parcel.id,
      line_item_ids: lineIds(parcel),
      options,
      selected_option_id: selected?.id ?? null,
    }
  })
  const lines = groups.length > 0 ? groups.flatMap((group) => group.line_item_ids) : undefined

  return {
    methods: [
      compact({
        id: 'shipping',
        type: 'shipping',
        line_item_ids: [...new Set(lines ?? list(json.items).map((line) => line.id))],
        destinations: address ? [destination(address)] : undefined,
        selected_destination_id: address?.id,
        groups: presentList(groups),
      }),
    ],
  }
}

function lineIds(parcel: Json) {
  return [...new Set(list(parcel.items).map((item) => item.item_id))]
}

/**
 * The rates an agent can choose. Left out are one whose price the store sets
 * later, and one collected at a pickup point the buyer picks on a map.
 */
function deliveryOptions(parcel: Json, currency: unknown) {
  return list(parcel.delivery_rates).flatMap((rate) => {
    // The Store API's total is the cost less its discount, before any tax added on top.
    const price = minor(rate.total ?? rate.cost, currency)
    const method = isObject(rate.delivery_method) ? rate.delivery_method : {}
    if (price === undefined || rate.unpriced === true || method.pickup_point === true) return []
    const cost = minor(rate.cost, currency) ?? price
    const tax = price === 0 ? 0 : (minor(rate.additional_tax_total, currency) ?? 0)
    return [
      compact({
        id: rate.id,
        title: rate.name,
        carrier: present(rate.carrier),
        latest_fulfillment_time: endOfDay(rate.estimated_delivery_date),
        totals: totalRows([
          ['fulfillment', cost],
          ['discount', price - cost],
          ['tax', tax],
          ['total', price + tax],
        ]),
      }),
    ]
  })
}

/** The end of a day given as a date alone. Its start would read as the day before in the Americas. */
function endOfDay(date: unknown): string | undefined {
  return timestamp(
    typeof date === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(date) ? `${date}T23:59:59Z` : date,
  )
}

function destination(address: Json) {
  return compact({
    id: address.id,
    type: 'shipping_address',
    first_name: present(address.first_name),
    last_name: present(address.last_name),
    street_address: present(address.address1),
    extended_address: present(address.address2),
    address_locality: present(address.city),
    address_region: present(address.state_code) ?? present(address.state_name),
    postal_code: present(address.postal_code),
    address_country: present(address.country_code),
    phone_number: present(address.phone),
  })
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
  | 'ready_for_complete'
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

const DESTINATIONS = '$.fulfillment.methods[0].destinations'
const GROUPS = '$.fulfillment.methods[0].groups'

/** What the Store API still asks for that an agent can send, and where. Anything else is the buyer's. */
const AGENT_CAN_SEND = new Map<string, { code?: string; path: string }>(
  Object.entries({
    email_required: { path: '$.buyer.email' },
    ship_address_required: { path: DESTINATIONS },
    ship_address_outside_market: { code: 'address_undeliverable', path: `${DESTINATIONS}[0]` },
    delivery_unavailable: { code: 'address_undeliverable', path: `${DESTINATIONS}[0]` },
    delivery_method_required: { path: GROUPS },
    not_available_in_market: { code: 'item_unavailable', path: '$.line_items' },
    not_orderable: { code: 'item_unavailable', path: '$.line_items' },
    quantity_rule_violated: { path: '$.line_items' },
    order_minimum_not_met: { path: '$.line_items' },
  }),
)

function nextStep(
  json: Json,
  fulfillment: ReturnType<typeof checkoutFulfillment>,
  continueUrl: string | null | undefined,
  handlers: PaymentHandlers,
  canComplete: boolean,
): NextStep {
  const stop = (code: string, content: string, severity: Severity, path?: string): UcpMessage =>
    compact({ type: 'error', code, content, severity, path }) as unknown as UcpMessage

  if (json.payment_in_progress === true) {
    return { status: 'complete_in_progress', messages: [paymentInProgress()] }
  }
  if (list(json.items).length === 0) {
    const content = 'The checkout has no items. Add line_items with update_checkout.'
    return {
      status: 'incomplete',
      messages: [stop('empty_cart', content, 'recoverable', '$.line_items')],
    }
  }
  const groups = list(fulfillment?.methods[0].groups)
  const requirements = list(json.requirements)
  const needsAddress = requirements.some(({ code }) => code === 'ship_address_required')
  const missing = requirements.flatMap((requirement) => {
    const code = String(requirement.code)
    // Paying comes last, here or on the store's own checkout.
    if (code === 'payment_required') return []
    // With no parcels there is no option to choose: the address comes first, or nothing ships to it.
    if (code === 'delivery_method_required' && groups.length === 0) {
      if (needsAddress) return []
      if (isObject(json.shipping_address)) {
        const content =
          'Nothing in this checkout can be delivered to this address. Send another address or other items.'
        return [stop('address_undeliverable', content, 'recoverable', `${DESTINATIONS}[0]`)]
      }
    }
    const sendable = AGENT_CAN_SEND.get(code)
    const content = String(requirement.message)
    return sendable
      ? [stop(sendable.code ?? code, content, 'recoverable', sendable.path)]
      : [stop(code, content, 'requires_buyer_input')]
  })
  const undecided = groups.flatMap((group, index) => {
    if (group.selected_option_id !== null) return []
    const path = `${GROUPS}[${index}].selected_option_id`
    return list(group.options).length > 0
      ? [stop('delivery_method_required', 'Choose a delivery option.', 'recoverable', path)]
      : [
          stop(
            'delivery_choice_required',
            "The buyer chooses this delivery on the store's own checkout.",
            'requires_buyer_input',
            path,
          ),
        ]
  })

  const signIn =
    json.sign_in_required === true
      ? [
          stop(
            'identity_required',
            "This store sells to signed-in customers only. The buyer signs in on the store's own checkout.",
            'requires_buyer_input',
          ),
        ]
      : []

  const messages = [...missing, ...undecided, ...signIn]
  const needsBuyer = messages.some(({ severity }) => severity !== 'recoverable')
  const payable = canComplete && (owesNothing(json) || Object.keys(handlers).length > 0)
  // Escalating promises a page to send the buyer to, and this store has none.
  if (!continueUrl && (needsBuyer || !payable)) {
    const content =
      'The buyer cannot finish here: this checkout needs a step this agent cannot take, and the store has no web checkout to send them to.'
    return {
      status: 'incomplete',
      messages: [stop('checkout_unavailable', content, 'unrecoverable')],
    }
  }
  if (needsBuyer) return { status: 'requires_escalation', messages }
  if (messages.length > 0) return { status: 'incomplete', messages }
  if (payable) return { status: 'ready_for_complete', messages }

  const content =
    "This checkout cannot be completed through this agent. Give the buyer continue_url to finish on the store's own checkout; everything saved here is kept."
  return {
    status: 'requires_escalation',
    messages: [stop('buyer_handoff', content, 'requires_buyer_input')],
  }
}

/** Said of a checkout whose payment the store has, or may have, taken. */
export function paymentInProgress(): UcpMessage {
  const content =
    'The store is processing the payment. Do not pay again. Read the checkout with get_checkout until its status is completed. If it stays the same or goes back to ready_for_complete, repeat complete_checkout exactly, with the same instrument and idempotency key.'
  return { type: 'info', code: 'payment_in_progress', content }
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

/** The specification's codes for a refused discount code. Any other refusal is `discount_code_invalid`. */
const DISCOUNT_REFUSALS: Record<string, string> = {
  coupon_code_expired: 'discount_code_expired',
  coupon_code_already_applied: 'discount_code_already_applied',
  coupon_code_better_exists: 'discount_code_combination_disallowed',
  discount_code_not_kept: 'discount_code_combination_disallowed',
  coupon_code_not_eligible: 'discount_code_user_ineligible',
}

/** What the Store API says changed in a cart, such as a line that sold out, with the line or code it is about. */
function warnings(json: Json, codes: string[] = []): UcpMessage[] {
  const lines = list(json.items)
  return list(json.warnings).map((warning) => {
    const refused = present(warning.discount_code)
    if (refused) {
      const position = codes.findIndex(
        (code) => code.trim().toLowerCase() === refused.toLowerCase(),
      )
      return compact({
        type: 'warning',
        code: DISCOUNT_REFUSALS[String(warning.code)] ?? 'discount_code_invalid',
        content: warning.message,
        path: position < 0 ? '$.discounts.codes' : `$.discounts.codes[${position}]`,
      }) as unknown as UcpMessage
    }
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
