import type { Json } from '../../json'
import { compact, isObject } from '../../json'
import type { StoreOperations } from '../store'
import type { CartCredentials } from '../storefront-link'
import type { UcpMessage } from '../ucp'
import * as ucp from '../ucp'
import { CONTEXT_SCHEMA, localization, META_SCHEMA, SIGNALS_SCHEMA } from './input'
import type { JsonSchema, StoreTool, StoreToolContext, StoreToolResult } from './tool'
import { refusalFor } from './tool'

// The UCP cart, checkout and order tools. A Spree cart is already its own
// checkout, so the two share one id and the same Store API calls, and differ
// only in the object they answer with.

type Kind = 'cart' | 'checkout'

/** The largest quantity the Store API can store. */
const MAX_QUANTITY = 2_147_483_647

const LINE_ITEMS_SCHEMA: JsonSchema = {
  type: 'array',
  description:
    'Every line to hold, as [{"item": {"id": "variant_…"}, "quantity": 1}]. Only variant ids, from a product\'s variants.',
  items: {
    type: 'object',
    properties: {
      item: {
        type: 'object',
        properties: { id: { type: 'string', description: 'A variant id (variant_…).' } },
        required: ['id'],
      },
      quantity: { type: 'integer', minimum: 1 },
    },
    required: ['item', 'quantity'],
  },
}

const CONTENTS_SCHEMA = {
  line_items: LINE_ITEMS_SCHEMA,
  context: CONTEXT_SCHEMA,
  signals: SIGNALS_SCHEMA,
}

function idSchema(kind: Kind): JsonSchema {
  return { type: 'string', description: `The ${kind} id, as create_${kind} answered it.` }
}

function readSchema(kind: Kind): JsonSchema {
  return {
    type: 'object',
    properties: { meta: META_SCHEMA, id: idSchema(kind) },
    required: ['id'],
  }
}

const createCart: StoreTool = {
  name: 'create_cart',
  title: 'Create a cart',
  description:
    "Create a cart of variants, priced for the shopper's market, with its totals in minor units. The answer's id is the only key to this cart: keep it for every later call. Use it while the shopper is choosing; continue_url opens the cart on the store.",
  effect: 'create',
  inputSchema: {
    type: 'object',
    properties: {
      meta: META_SCHEMA,
      cart: {
        type: 'object',
        description: 'The cart: line_items and context.',
        properties: CONTENTS_SCHEMA,
        required: ['line_items'],
      },
    },
    required: ['cart'],
  },
  call: (ctx, args) => create(ctx, 'cart', args.cart),
}

const createCheckout: StoreTool = {
  name: 'create_checkout',
  title: 'Start a checkout',
  description:
    "Start a checkout, from a cart (checkout.cart_id, whose contents are then used) or from line_items. This server takes no payment: when status is requires_escalation, give the shopper continue_url to finish on the store's own checkout. Amounts are in minor units. The answer's id is the only key to this checkout.",
  effect: 'create',
  inputSchema: {
    type: 'object',
    properties: {
      meta: META_SCHEMA,
      checkout: {
        type: 'object',
        description: 'The checkout: cart_id, or line_items and context.',
        properties: {
          cart_id: { type: 'string', description: 'A cart id, as create_cart answered it.' },
          ...CONTENTS_SCHEMA,
        },
      },
    },
    required: ['checkout'],
  },
  call: async (ctx, args) => {
    const { checkout } = args
    if (!isObject(checkout) || checkout.cart_id == null) return create(ctx, 'checkout', checkout)
    return read(ctx, 'checkout', checkout.cart_id, notApplied(checkout))
  },
}

const getCart: StoreTool = {
  name: 'get_cart',
  title: 'Read a cart',
  description:
    'Read a cart by its id, with current prices and totals in minor units. Read it again before quoting a total: prices and stock change.',
  inputSchema: readSchema('cart'),
  call: (ctx, args) => read(ctx, 'cart', args.id),
}

const getCheckout: StoreTool = {
  name: 'get_checkout',
  title: 'Read a checkout',
  description:
    "Read a checkout by its id: its status, lines and totals in minor units. Once the shopper continues on the store's own checkout it is theirs, and this id answers not_found.",
  inputSchema: readSchema('checkout'),
  call: (ctx, args) => read(ctx, 'checkout', args.id),
}

function updateTool(kind: Kind): StoreTool {
  return {
    name: `update_${kind}`,
    title: `Update a ${kind}`,
    description: `Replace the contents of a ${kind}. Send every line it should hold: a line left out is removed, and an empty list empties it. A context.address_country moves it to that country's market and prices, and a context.language changes its language.`,
    effect: 'update',
    inputSchema: {
      type: 'object',
      properties: {
        meta: META_SCHEMA,
        id: idSchema(kind),
        [kind]: {
          type: 'object',
          description: `The whole ${kind}: every line item, and context.`,
          properties: CONTENTS_SCHEMA,
          required: ['line_items'],
        },
      },
      required: ['id', kind],
    },
    call: (ctx, args) => update(ctx, kind, args.id, args[kind]),
  }
}

const cancelCart: StoreTool = {
  name: 'cancel_cart',
  title: 'Cancel a cart',
  description: 'Cancel a cart. Answers with the cart as it was; its id stops working.',
  effect: 'delete',
  inputSchema: readSchema('cart'),
  call: (ctx, args) => cancel(ctx, 'cart', args.id),
}

const cancelCheckout: StoreTool = {
  name: 'cancel_checkout',
  title: 'Cancel a checkout',
  description:
    'Cancel a checkout that has not been paid. Needs meta["idempotency-key"]. Answers with the checkout as it was, with the status canceled; its id, and its cart\'s, stops working.',
  effect: 'delete',
  inputSchema: {
    type: 'object',
    properties: {
      meta: {
        ...META_SCHEMA,
        properties: {
          ...(META_SCHEMA.properties as Json),
          'idempotency-key': { type: 'string', description: 'A unique key for this call.' },
        },
        required: ['idempotency-key'],
      },
      id: idSchema('checkout'),
    },
    required: ['meta', 'id'],
  },
  call: async (ctx, args) => {
    const key = ctx.meta?.['idempotency-key']
    if (typeof key !== 'string' || key.trim() === '') {
      return ucp.error(
        'invalid',
        'Send a unique key for this call as meta["idempotency-key"].',
        'checkout',
        { severity: 'recoverable' },
      )
    }
    return cancel(ctx, 'checkout', args.id)
  },
}

const getOrder: StoreTool = {
  name: 'get_order',
  title: 'Read an order',
  description:
    "Read the order a checkout became, by the checkout's id: its items, what has shipped so far with tracking, and its totals in minor units. An order the shopper placed after continuing on the store's own checkout answers not_found, as it is theirs.",
  inputSchema: {
    type: 'object',
    properties: {
      meta: META_SCHEMA,
      id: { type: 'string', description: 'The order id, which is the id of its checkout.' },
    },
    required: ['id'],
  },
  call: async ({ store, orderUrl }, args) => {
    const cart = ucp.parseCartId(args.id)
    if (!cart) return orderNotFound()

    try {
      const json = await purchase(store, cart)
      if (!ucp.isPlaced(json)) return orderInProgress()
      return ucp.order(json, { id: ucp.cartId(cart), permalinkUrl: orderUrl(cart) })
    } catch (caught) {
      return isMissing(caught) ? orderNotFound() : failure(caught, 'order')
    }
  },
}

async function create(
  { store, checkoutUrl }: StoreToolContext,
  kind: Kind,
  payload: unknown,
): Promise<StoreToolResult> {
  const contents = readContents(payload, kind)
  if (!contents.ok) return contents.answer

  let created: Awaited<ReturnType<StoreOperations['carts']['create']>>
  try {
    created = await store.carts.create(
      { items: contents.items },
      localization(contents.payload.context),
    )
  } catch (caught) {
    return failure(caught, kind)
  }
  return present(created as unknown as Json, created, kind, checkoutUrl, contents.messages)
}

async function read(
  { store, checkoutUrl, orderUrl }: StoreToolContext,
  kind: Kind,
  id: unknown,
  messages: UcpMessage[] = [],
): Promise<StoreToolResult> {
  const cart = ucp.parseCartId(id)
  if (!cart) return notFound(kind)

  let json: Json
  try {
    json = (await store.carts.get(cart)) as unknown as Json
  } catch (caught) {
    if (!isMissing(caught)) return failure(caught, kind)
    return finished(store, cart, kind, caught, orderUrl)
  }
  return present(json, cart, kind, checkoutUrl, messages)
}

async function update(
  { store, checkoutUrl }: StoreToolContext,
  kind: Kind,
  id: unknown,
  payload: unknown,
): Promise<StoreToolResult> {
  const cart = ucp.parseCartId(id)
  if (!cart) return notFound(kind)
  const contents = readContents(payload, kind)
  if (!contents.ok) return contents.answer

  const { context } = contents.payload
  let json: Json
  try {
    const market = await marketFields(store, context)
    json = (await store.carts.update(
      cart,
      { ...market, items: contents.items, replace_items: true },
      localization(context),
    )) as unknown as Json
  } catch (caught) {
    if (isMissing(caught)) return finished(store, cart, kind, caught)
    return failure(caught, kind)
  }
  return present(json, cart, kind, checkoutUrl, contents.messages)
}

/** Answers with the cart as it was, which the specification asks for. The id is unknown from then on. */
async function cancel(
  { store }: StoreToolContext,
  kind: Kind,
  id: unknown,
): Promise<StoreToolResult> {
  const cart = ucp.parseCartId(id)
  if (!cart) return notFound(kind)

  try {
    // Read first: only a cart that could be read is deleted, so an agent told
    // the call failed still has its cart.
    const json = (await store.carts.get(cart)) as unknown as Json
    await store.carts.delete(cart)
    return kind === 'cart'
      ? ucp.cart(json, { id: ucp.cartId(cart) })
      : ucp.canceledCheckout(json, ucp.cartId(cart))
  } catch (caught) {
    if (isMissing(caught)) return finished(store, cart, kind, caught)
    return failure(caught, kind)
  }
}

function present(
  json: Json,
  { id, token }: CartCredentials,
  kind: Kind,
  checkoutUrl: StoreToolContext['checkoutUrl'],
  messages: UcpMessage[],
): StoreToolResult {
  const cart = { id, token }
  const details = { id: ucp.cartId(cart), continueUrl: checkoutUrl(cart), messages }
  return kind === 'cart' ? ucp.cart(json, details) : ucp.checkout(json, details)
}

/**
 * The answer for a cart the Store API no longer serves. A token it refused is
 * not looked up again: the buyer took the cart over. Otherwise the cart may
 * have become an order, which a checkout reads as completed and nothing can
 * change any more. Only a read passes `orderUrl`.
 */
async function finished(
  store: StoreOperations,
  cart: CartCredentials,
  kind: Kind,
  caught: unknown,
  orderUrl?: StoreToolContext['orderUrl'],
): Promise<StoreToolResult> {
  if (refusalFor(caught).status !== 404) return notFound(kind)

  try {
    const order = await purchase(store, cart)
    if (kind === 'checkout' && orderUrl) {
      const id = ucp.cartId(cart)
      return ucp.isPlaced(order)
        ? ucp.completedCheckout(order, { id, permalinkUrl: orderUrl(cart) })
        : ucp.completingCheckout(order, id)
    }
    return ucp.error(
      'not_allowed',
      `This ${kind} is completed and cannot be changed. Read the order with get_order.`,
      kind,
    )
  } catch (failed) {
    return isMissing(failed) ? notFound(kind) : failure(failed, kind)
  }
}

/** Read through the cart, so a checkout divided between sellers answers with the whole purchase. */
async function purchase(store: StoreOperations, cart: CartCredentials): Promise<Json> {
  return (await store.orders.getByCart(cart)) as unknown as Json
}

/**
 * The market an update moves a cart to, with the currency it sells in and the
 * shopper's language when it offers that. A country no market sells in leaves
 * the cart where it is. A language sent without a country changes only the
 * language, when the store sells in it.
 */
async function marketFields(store: StoreOperations, context: unknown) {
  const { country, locale } = localization(context)
  if (!country) {
    if (!locale) return {}
    const { data } = await store.markets.list()
    const supported = data.flatMap((market) => market.supported_locales ?? [])
    return compact({ locale: supported.find((candidate) => candidate === locale) })
  }

  try {
    const market = await store.markets.resolve(country)
    return compact({
      market_id: market.id,
      currency: market.currency,
      locale: market.supported_locales?.find((supported) => supported === locale),
    })
  } catch (caught) {
    if (refusalFor(caught).status === 404) return {}
    throw caught
  }
}

type Contents =
  | {
      ok: true
      payload: Json
      items: Array<{ variant_id: string; quantity: number }>
      messages: UcpMessage[]
    }
  | { ok: false; answer: StoreToolResult }

/**
 * The lines a payload lists, as the Store API's cart items. Only variants go
 * in a cart: a product id is refused with the fix, never swapped for one of
 * its variants.
 */
function readContents(payload: unknown, kind: Kind): Contents {
  const refuse = (code: string, content: string, path: string): Contents => ({
    ok: false,
    answer: ucp.error(code, content, kind, { severity: 'recoverable', path }),
  })
  if (!isObject(payload)) {
    return refuse(
      'invalid',
      `${kind} must be an object, as this tool's input schema describes.`,
      `$.${kind}`,
    )
  }
  if (!Array.isArray(payload.line_items)) {
    return refuse(
      'invalid',
      `Send line_items: the list of every line the ${kind} should hold.`,
      '$.line_items',
    )
  }

  // The cart keeps one line per variant, and the last entry for it would win.
  const quantities = new Map<string, number>()
  for (const [index, line] of payload.line_items.entries()) {
    const path = `$.line_items[${index}]`
    if (!isObject(line) || !isObject(line.item)) {
      return refuse(
        'invalid_item',
        'Each line item is {"item": {"id": "<variant id>"}, "quantity": 1}.',
        `${path}.item`,
      )
    }
    const { id } = line.item
    if (typeof id !== 'string' || !id.startsWith('variant_')) {
      return refuse(
        'invalid_item',
        "Only a variant id (variant_…) goes in a cart. Put the id of one of the product's variants, from get_product, here.",
        `${path}.item.id`,
      )
    }
    const quantity = line.quantity ?? 1
    const total = (quantities.get(id) ?? 0) + (Number.isInteger(quantity) ? Number(quantity) : 0)
    if (!Number.isInteger(quantity) || Number(quantity) < 1 || total > MAX_QUANTITY) {
      return refuse(
        'invalid_quantity',
        'A quantity is a whole number, at least 1. Leave a line out to remove it.',
        `${path}.quantity`,
      )
    }
    quantities.set(id, total)
  }

  return {
    ok: true,
    payload,
    items: [...quantities].map(([variant_id, quantity]) => ({ variant_id, quantity })),
    messages: notApplied(payload),
  }
}

/** What an agent may send that the buyer enters on the store's checkout for now. */
const BUYER_ENTERS = ['buyer', 'fulfillment', 'discounts', 'payment']

function notApplied(payload: Json): UcpMessage[] {
  return BUYER_ENTERS.filter((field) => payload[field] != null).map((field) => ({
    type: 'info',
    code: 'not_applied',
    content: `${field} was not saved. The buyer enters it on the store's own checkout.`,
  }))
}

/**
 * Whether the Store API has no such cart for this token: there is none, the
 * token is refused because the buyer replaced it, or the cart now belongs to
 * a signed-in customer. An agent is told the same for each. A missing variant
 * is not one of them.
 */
function isMissing(caught: unknown): boolean {
  const { status, code } = refusalFor(caught)
  return (
    (status === 404 && code !== 'variant_not_found') ||
    (status === 403 && code === 'access_denied') ||
    (status === 401 && code === 'authentication_required')
  )
}

/** The Store API's own refusal, in its own words, which the agent can correct and retry. */
function failure(caught: unknown, capability: Kind | 'order'): StoreToolResult {
  const refusal = refusalFor(caught)
  if (refusal.code === 'variant_not_found') {
    return ucp.error(
      'item_unavailable',
      'One of these variants is not for sale here. Look the products up again with lookup_catalog, then send the lines without it.',
      capability,
      { severity: 'recoverable', path: '$.line_items' },
    )
  }
  return ucp.error(refusal.code || 'invalid', refusal.message, capability, {
    severity: 'recoverable',
  })
}

function notFound(kind: Kind) {
  return ucp.error(
    'not_found',
    `No ${kind} with this id. One the buyer continued on the store's own checkout is theirs now and no longer reachable here; otherwise start a new one with create_${kind}.`,
    kind,
  )
}

function orderInProgress() {
  return ucp.error(
    'order_in_progress',
    'The buyer has checked out and the store is still placing the order. Read it again in a moment.',
    'order',
    { severity: 'recoverable' },
  )
}

function orderNotFound() {
  return ucp.error(
    'not_found',
    "No order with this id. An order exists once the buyer has paid, and one placed on the store's own checkout is the buyer's to read.",
    'order',
  )
}

export const CART_TOOLS: StoreTool[] = [
  createCart,
  getCart,
  updateTool('cart'),
  cancelCart,
  createCheckout,
  getCheckout,
  updateTool('checkout'),
  cancelCheckout,
  getOrder,
]
