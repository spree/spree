import { ID_PREFIXES } from '@spree/core'
import type { Json } from '../../json'
import { compact, isObject } from '../../json'
import type { Localization, StoreOperations } from '../store'
import type { CartCredentials } from '../storefront-link'
import type { UcpMessage } from '../ucp'
import * as ucp from '../ucp'
import {
  BUYER_SCHEMA,
  type CartDetails,
  DetailRefused,
  DISCOUNTS_SCHEMA,
  FULFILLMENT_SCHEMA,
  notApplied,
  readDetails,
  refusedPath,
} from './cart-details'
import { CONTEXT_SCHEMA, localization, META_SCHEMA, SIGNALS_SCHEMA } from './input'
import { failed, payAndPlace, readPayment } from './payment'
import type { JsonSchema, StoreTool, StoreToolContext, StoreToolResult } from './tool'
import { isSpreeError, refusalFor } from './tool'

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
  buyer: BUYER_SCHEMA,
  discounts: DISCOUNTS_SCHEMA,
  context: CONTEXT_SCHEMA,
  signals: SIGNALS_SCHEMA,
}

function contentsSchema(kind: Kind) {
  return kind === 'cart' ? CONTENTS_SCHEMA : { ...CONTENTS_SCHEMA, fulfillment: FULFILLMENT_SCHEMA }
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

/** The metadata of a call that takes an idempotency key. */
const KEYED_META_SCHEMA: JsonSchema = {
  ...META_SCHEMA,
  properties: {
    ...(META_SCHEMA.properties as Json),
    'idempotency-key': {
      type: 'string',
      description: 'A unique key for this call, sent again only to repeat this very call.',
    },
  },
  required: ['idempotency-key'],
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
        description: 'The cart: line_items, context, buyer and discounts.',
        properties: contentsSchema('cart'),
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
    "Start a checkout, from a cart (checkout.cart_id, whose contents are then used) or from line_items, with the buyer's email and shipping address when you know them. While status is incomplete, messages say what to send next with update_checkout. When it is ready_for_complete, pay with complete_checkout; when it is requires_escalation, give the shopper continue_url to finish on the store's own checkout. Amounts are in minor units. The answer's id is the only key to this checkout.",
  effect: 'create',
  inputSchema: {
    type: 'object',
    properties: {
      meta: META_SCHEMA,
      checkout: {
        type: 'object',
        description:
          'The checkout: cart_id, or line_items and context; and buyer, fulfillment and discounts.',
        properties: {
          cart_id: { type: 'string', description: 'A cart id, as create_cart answered it.' },
          ...contentsSchema('checkout'),
        },
      },
    },
    required: ['checkout'],
  },
  call: async (ctx, args) => {
    const { checkout } = args
    if (!isObject(checkout) || checkout.cart_id == null) return create(ctx, 'checkout', checkout)
    return convert(ctx, checkout.cart_id, checkout)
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
    "Read a checkout by its id: its status, what is still missing, lines, delivery options, ways to pay (ucp.payment_handlers) and totals in minor units. Once the shopper continues on the store's own checkout it is theirs, and this id answers not_found.",
  inputSchema: readSchema('checkout'),
  call: (ctx, args) => read(ctx, 'checkout', args.id),
}

function updateTool(kind: Kind): StoreTool {
  return {
    name: `update_${kind}`,
    title: `Update a ${kind}`,
    description: `Replace the contents of a ${kind}. Send every line it should hold: a line left out is removed, and an empty list empties it. ${
      kind === 'checkout'
        ? "Also saves the buyer's email, the shipping address, the chosen delivery options and discount codes; one of these left out stays as it is. A change of lines or address can change the delivery, so check selected_option_id in the answer. The shipping address decides the market and its prices; context.address_country does not change them"
        : "Also saves the buyer's email and discount codes; one left out stays as it is. A context.address_country moves it to that country's market and prices, unless it has a shipping address"
    }, and a context.language changes its language.`,
    effect: 'update',
    inputSchema: {
      type: 'object',
      properties: {
        meta: META_SCHEMA,
        id: idSchema(kind),
        [kind]: {
          type: 'object',
          description: `The whole ${kind}: every line item, and what else changes.`,
          properties: contentsSchema(kind),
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
      meta: KEYED_META_SCHEMA,
      id: idSchema('checkout'),
    },
    required: ['meta', 'id'],
  },
  call: async (ctx, args) => {
    return idempotencyKey(ctx) ? cancel(ctx, 'checkout', args.id) : keyMissing()
  },
}

const completeCheckout: StoreTool = {
  name: 'complete_checkout',
  title: 'Pay and place the order',
  description:
    'Pay for a checkout whose status is ready_for_complete and place its order. The shopper must have confirmed this purchase and its total. Send exactly one instrument, with a credential issued for one of the checkout\'s ucp.payment_handlers, never a card number; a checkout with nothing to pay needs none. Needs meta["idempotency-key"]. After complete_in_progress read get_checkout and do not pay again. After payment_failed send another instrument, with a new key.',
  effect: 'update',
  inputSchema: {
    type: 'object',
    properties: {
      meta: KEYED_META_SCHEMA,
      id: idSchema('checkout'),
      checkout: {
        type: 'object',
        description: 'How the checkout is paid.',
        properties: {
          payment: {
            type: 'object',
            properties: {
              instruments: {
                type: 'array',
                maxItems: 1,
                items: {
                  type: 'object',
                  description:
                    "The instrument, as the handler's specification describes it. handler_id is the handler's id in ucp.payment_handlers.",
                  properties: {
                    id: { type: 'string' },
                    handler_id: { type: 'string' },
                    type: { type: 'string' },
                    credential: { type: 'object' },
                  },
                  required: ['handler_id', 'type', 'credential'],
                },
              },
            },
          },
        },
      },
    },
    required: ['meta', 'id', 'checkout'],
  },
  call: async (ctx, args) => {
    const key = idempotencyKey(ctx)
    return key ? complete(ctx, args.id, args.checkout, key) : keyMissing()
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

function idempotencyKey({ meta }: StoreToolContext): string | undefined {
  const key = meta?.['idempotency-key']
  return typeof key === 'string' && key.trim() !== '' ? key : undefined
}

function keyMissing() {
  const content = 'Send a unique key for this call as meta["idempotency-key"].'
  return ucp.error('invalid', content, 'checkout', { severity: 'recoverable' })
}

/** Reads the cart, pays and places the order: at most four Store API calls, one more than any other tool. */
async function complete(
  ctx: StoreToolContext,
  id: unknown,
  payload: unknown,
  idempotencyKey: string,
): Promise<StoreToolResult> {
  const { store, checkoutUrl, orderUrl } = ctx
  const cart = ucp.parseCartId(id)
  if (!cart) return notFound('checkout')

  let json: Json
  try {
    json = (await store.carts.get(cart)) as unknown as Json
  } catch (caught) {
    // A repeated call finds the order the first one placed.
    if (isMissing(caught)) return finished(store, cart, 'checkout', caught, orderUrl)
    return failure(caught, 'checkout')
  }

  let handlers = await payableWith(ctx, json)
  const answer = (outcome?: ucp.NextStep, links?: ucp.UcpLink[]) =>
    ucp.checkout(json, {
      id: ucp.cartId(cart),
      continueUrl: checkoutUrl(cart),
      handlers,
      outcome,
      links,
    })
  const current = answer()
  // A payment in progress may be this very call's, repeated after its answer was lost.
  if (current.status !== 'ready_for_complete' && current.status !== 'complete_in_progress') {
    return answer(undefined, await policyLinks(ctx, 'checkout'))
  }
  // Reading the cart just took a line or a code off it, so the shopper has not
  // confirmed this total. The next read no longer says so.
  if (
    current.status === 'ready_for_complete' &&
    Array.isArray(json.warnings) &&
    json.warnings.length > 0
  ) {
    return answer(undefined, await policyLinks(ctx, 'checkout'))
  }

  const payment = ucp.owesNothing(json) ? undefined : readPayment(json, handlers, payload)
  if (payment && 'problem' in payment) {
    if (current.status === 'complete_in_progress') return current
    const links = await policyLinks(ctx, 'checkout')
    return answer({ status: 'incomplete', messages: [payment.problem] }, links)
  }

  const attempt = await payAndPlace(store, cart, payment, {
    idempotencyKey,
    hasWebCheckout: checkoutUrl(cart) !== null,
  })
  if ('placed' in attempt) return placedCheckout(attempt.placed, cart, orderUrl)
  if ('outcome' in attempt) {
    // This instrument may have been declined while another payment holds the cart.
    if (attempt.unpaid && current.status === 'complete_in_progress') {
      const latest = await store.carts.get(cart).catch(() => null)
      if (latest?.payment_in_progress !== false) return current
    }
    return answer(attempt.outcome)
  }

  const { refused } = attempt
  if (isMissing(refused)) return finished(store, cart, 'checkout', refused, orderUrl)
  // A payment taken earlier still stands, whatever this call was refused for.
  if (current.status === 'complete_in_progress') return current
  // Placing quoted the checkout again, so the shopper confirms what it is now.
  if (refusalFor(refused).code === 'cart_changed') {
    json = await store.carts.get(cart).then(
      (latest) => latest as unknown as Json,
      () => json,
    )
    handlers = await payableWith(ctx, json)
  }
  const refusal = refusalMessage(refused)
  const message = payment ? failed(refusal.content) : refusal
  return answer({ status: 'incomplete', messages: [message] })
}

/** How this agent can pay a cart. Its profile is fetched only when the store offers something to match. */
async function payableWith(ctx: StoreToolContext, json: Json): Promise<ucp.PaymentHandlers> {
  if (!ctx.canComplete) return {}
  const offered = ucp.paymentHandlers(json.payment_methods)
  if (Object.keys(offered).length === 0) return offered
  return ucp.paymentHandlers(json.payment_methods, await ctx.agentProfile())
}

async function create(
  ctx: StoreToolContext,
  kind: Kind,
  payload: unknown,
): Promise<StoreToolResult> {
  const { store } = ctx
  const contents = readContents(payload, kind)
  if (!contents.ok) return contents.answer
  const { details } = contents

  const localized = shopper(contents)
  // Read first, so a failure here cannot lose a cart that was just created.
  const links = await policyLinks(ctx, kind)
  let created: Awaited<ReturnType<StoreOperations['carts']['create']>>
  try {
    created = await store.carts.create(
      compact({ items: contents.items, email: details.email, shipping_address: details.address }),
      localized,
    )
  } catch (caught) {
    return failure(caught, kind)
  }

  const cart = { id: created.id, token: created.token }
  const messages = [...details.messages]
  if (details.choices) {
    messages.push(
      notApplied('No delivery was chosen: choose from the options in this answer, by their ids.'),
    )
  }
  let json = created as unknown as Json
  // The Store API takes codes only on an update.
  if (details.codes?.length) {
    try {
      const updated = await store.carts.update(cart, { discount_codes: details.codes }, localized)
      // Only the first answer says which lines were left out.
      json = withWarnings(updated as unknown as Json, json.warnings)
    } catch (caught) {
      messages.unshift(refusalMessage(caught))
      return present(ctx, json, cart, kind, { messages, links })
    }
  }
  return present(ctx, json, cart, kind, { messages, links, codes: details.codes })
}

/**
 * A cart as its checkout. The cart's own lines, market, buyer and codes win
 * over what is sent beside its id, as the specification asks; what the cart
 * does not have yet is added.
 */
async function convert(
  ctx: StoreToolContext,
  id: unknown,
  payload: Json,
): Promise<StoreToolResult> {
  const details = detailsOr(payload, 'checkout')
  if ('answer' in details) return details.answer
  const cart = ucp.parseCartId(id)
  if (!cart || !(details.email || details.address || details.choices || details.codes?.length)) {
    return read(ctx, 'checkout', id, details.messages)
  }

  let json: Json
  try {
    json = (await ctx.store.carts.get(cart)) as unknown as Json
  } catch (caught) {
    if (isMissing(caught)) return finished(ctx.store, cart, 'checkout', caught, ctx.orderUrl)
    return failure(caught, 'checkout')
  }
  const hasCodes = ucp.heldCodes(json).length > 0
  const codes = hasCodes ? undefined : details.codes
  const changes = compact({
    email: json.email ? undefined : details.email,
    shipping_address: details.address,
    fulfillments: details.choices,
    discount_codes: codes,
  })
  const messages = [...details.messages]
  if (Object.keys(changes).length === 0) {
    return present(ctx, json, cart, 'checkout', {
      messages,
      links: await policyLinks(ctx, 'checkout'),
    })
  }

  try {
    const updated = await ctx.store.carts.update(cart, changes)
    return present(ctx, updated as unknown as Json, cart, 'checkout', {
      messages: [...messages, ...deliveryToCheck(details)],
      links: await policyLinks(ctx, 'checkout'),
      codes,
    })
  } catch (caught) {
    if (isMissing(caught)) return notFound('checkout')
    // The cart is still a checkout, only without what was refused.
    messages.unshift(conversionRefusal(caught))
    return present(ctx, json, cart, 'checkout', {
      messages,
      links: await policyLinks(ctx, 'checkout'),
    })
  }
}

async function read(
  ctx: StoreToolContext,
  kind: Kind,
  id: unknown,
  messages: UcpMessage[] = [],
): Promise<StoreToolResult> {
  const cart = ucp.parseCartId(id)
  if (!cart) return notFound(kind)

  let json: Json
  try {
    json = (await ctx.store.carts.get(cart)) as unknown as Json
  } catch (caught) {
    if (!isMissing(caught)) return failure(caught, kind)
    return finished(ctx.store, cart, kind, caught, ctx.orderUrl)
  }
  return present(ctx, json, cart, kind, { messages, links: await policyLinks(ctx, kind) })
}

async function update(
  ctx: StoreToolContext,
  kind: Kind,
  id: unknown,
  payload: unknown,
): Promise<StoreToolResult> {
  const { store } = ctx
  const cart = ucp.parseCartId(id)
  if (!cart) return notFound(kind)
  const contents = readContents(payload, kind)
  if (!contents.ok) return contents.answer
  const { details, items } = contents

  let localized = shopper(contents)
  let found = false
  let json: Json
  try {
    // Moving to the country the context guesses would drop a saved address. A
    // cart is read to see whether it has one. A checkout has no call to spare
    // for that, so only an address moves it.
    if (localized.country && !details.country) {
      let country: string | undefined
      if (kind === 'cart') {
        country = (await store.carts.get(cart)).shipping_address?.country_code ?? localized.country
        found = true
      }
      localized = { ...localized, country }
    }
    const market = await marketFields(store, localized)
    json = (await store.carts.update(
      cart,
      compact({
        ...market,
        items,
        replace_items: true,
        email: details.email,
        shipping_address: details.address,
        fulfillments: details.choices,
        discount_codes: details.codes,
      }),
      localized,
    )) as unknown as Json
  } catch (caught) {
    // One that was there a moment ago was just taken over or completed. Reading
    // its order would be a fourth call.
    if (isMissing(caught)) return found ? justLeft(kind) : finished(store, cart, kind, caught)
    // The specification asks for the checkout as it is, beside the refusal.
    if (kind === 'checkout' && refusalFor(caught).code === 'completion_in_progress') {
      const current = await store.carts.get(cart).catch(() => null)
      if (current) {
        return present(ctx, current as unknown as Json, cart, kind, {
          messages: [refusalMessage(caught)],
        })
      }
    }
    return failure(caught, kind)
  }
  return present(ctx, json, cart, kind, {
    messages: [...details.messages, ...deliveryToCheck(details)],
    links: await policyLinks(ctx, kind),
    codes: details.codes,
  })
}

/** The cart's market is kept here, so an address in another one is sent again to the tool that moves it. */
function conversionRefusal(caught: unknown): UcpMessage {
  const message = refusalMessage(caught)
  // The Store API keeps its own code for the response and names the reason in the details.
  const reason = isSpreeError(caught) ? caught.details?.code : undefined
  if (String(reason) !== 'ship_address_outside_market') return message
  const content =
    "The cart is priced for another country than this address, so none of the details sent with it were saved. Send them all with update_checkout, which moves the checkout to the address's country if the store sells there."
  return { ...message, content, path: '$.fulfillment.methods[0].destinations[0]' }
}

/** A choice sent with an address holds only when the cart already shipped there, which the answer shows. */
function deliveryToCheck({ address, choices }: CartDetails): UcpMessage[] {
  if (!address || !choices) return []
  const content =
    "An address and a delivery option were sent together. If the address is new, delivery started again from the store's default option: check selected_option_id, and choose again if needed."
  return [{ type: 'info', code: 'check_delivery_option', content }]
}

/** The country and language to answer in. A shipping address says more than the context, which is a guess. */
function shopper({ payload, details }: { payload: Json; details: CartDetails }) {
  const given = localization(payload.context)
  return details.country ? { ...given, country: details.country } : given
}

/**
 * The store's policies, which a checkout links to. Read in the store's own
 * language, whose slugs its pages answer to in any other. A checkout is worth
 * more than its links, so a failure leaves them out.
 */
async function policyLinks(
  { store, policyUrl }: StoreToolContext,
  kind: Kind,
): Promise<ucp.UcpLink[] | undefined> {
  if (kind !== 'checkout') return undefined
  try {
    const { data } = await store.policies.list({ limit: 100 })
    return ucp.policyLinks(data as unknown as Json[], policyUrl)
  } catch {
    return []
  }
}

function withWarnings(json: Json, earlier: unknown): Json {
  const warnings = [earlier, json.warnings].flatMap((value) => (Array.isArray(value) ? value : []))
  return { ...json, warnings }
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

async function present(
  ctx: StoreToolContext,
  json: Json,
  cart: CartCredentials,
  kind: Kind,
  answer: { messages: UcpMessage[]; links?: ucp.UcpLink[]; codes?: string[] },
): Promise<StoreToolResult> {
  const details = { ...answer, id: ucp.cartId(cart), continueUrl: ctx.checkoutUrl(cart) }
  if (kind === 'cart') return ucp.cart(json, details)
  const handlers = await payableWith(ctx, json)
  return ucp.checkout(json, { ...details, handlers, canComplete: ctx.canComplete })
}

function placedCheckout(
  order: Json,
  cart: CartCredentials,
  orderUrl: StoreToolContext['orderUrl'],
): StoreToolResult {
  const id = ucp.cartId(cart)
  return ucp.isPlaced(order)
    ? ucp.completedCheckout(order, { id, permalinkUrl: orderUrl(cart) })
    : ucp.completingCheckout(order, id)
}

/**
 * The answer for a cart the Store API no longer serves. A token it refused is
 * not looked up again: the buyer took the cart over. Otherwise the cart may
 * have become an order, which a checkout reads as completed and nothing can
 * change any more. Only a read and a completion pass `orderUrl`.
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
    if (kind === 'checkout' && orderUrl) return placedCheckout(order, cart, orderUrl)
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
async function marketFields(store: StoreOperations, { country, locale }: Localization) {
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
      details: CartDetails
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
    if (typeof id !== 'string' || !id.startsWith(`${ID_PREFIXES.variant}_`)) {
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

  const details = detailsOr(payload, kind)
  if ('answer' in details) return { ok: false, answer: details.answer }

  return {
    ok: true,
    payload,
    items: [...quantities].map(([variant_id, quantity]) => ({ variant_id, quantity })),
    details,
  }
}

/** The details a payload carries, or the refusal that says which one cannot be read. */
function detailsOr(payload: Json, kind: Kind): CartDetails | { answer: StoreToolResult } {
  try {
    return readDetails(payload, kind)
  } catch (caught) {
    if (!(caught instanceof DetailRefused)) throw caught
    const options = { severity: 'recoverable', path: caught.path } as const
    return { answer: ucp.error('invalid', caught.message, kind, options) }
  }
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
  const { code, content, severity, path } = refusalMessage(caught)
  return ucp.error(code, content, capability, { severity, path })
}

function refusalMessage(caught: unknown): UcpMessage {
  const refusal = refusalFor(caught)
  if (refusal.code === 'variant_not_found') {
    return {
      type: 'error',
      code: 'item_unavailable',
      content:
        'One of these variants is not for sale here. Look the products up again with lookup_catalog, then send the lines without it.',
      severity: 'recoverable',
      path: '$.line_items',
    }
  }
  const fields = isSpreeError(caught) ? Object.keys(caught.details ?? {}) : []
  return compact({
    type: 'error',
    code: refusal.code || 'invalid',
    content: refusal.message,
    severity: 'recoverable',
    path: fields.map(refusedPath).find((path) => path !== undefined),
  }) as unknown as UcpMessage
}

/** For a cart that was there earlier in the same call. */
function justLeft(kind: Kind) {
  return ucp.error(
    'not_found',
    `The buyer has just completed this ${kind} or continued it on the store's own checkout, so nothing was changed. Look for its order with get_order before starting a new one.`,
    kind,
  )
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
  completeCheckout,
  cancelCheckout,
  getOrder,
]
