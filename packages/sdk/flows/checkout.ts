// A guest checkout from an empty cart to a placed order, in the order a
// storefront makes the calls. Each call is a real `@spree/sdk` method; replace
// the base URL, the key and the addresses with your own.
//
// `startCheckout` runs on the server. With a method that is paid directly (a
// check, a bank transfer) it places the order in the same call. With a gateway
// such as Stripe it stops at the payment session: the browser confirms the
// payment with the gateway's own SDK and `session.external_data`, then the
// server calls `finishSessionCheckout`.
import {
  createClient,
  isOrderGroup,
  type Order,
  type OrderGroup,
  type PaymentSession,
  type RequestOptions,
} from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: 'pk_xxx',
})

export type CheckoutResult =
  | { kind: 'placed'; order: Order | OrderGroup }
  | { kind: 'confirm_payment'; cartId: string; spreeToken: string; session: PaymentSession }

export async function startCheckout(): Promise<CheckoutResult> {
  // 1. Pick something to buy. A product lists the variant to add by default.
  const { data: products } = await client.products.list({ limit: 1 })
  const variantId = products[0].default_variant_id

  // 2. Create a cart. Its `token` authorizes every later call on this guest
  //    cart, sent as `spreeToken`. A signed-in customer sends `token` (JWT).
  const created = await client.carts.create()
  const auth = { spreeToken: created.token }

  // 3. Add an item. Item calls answer with the whole updated cart.
  await client.carts.items.create(created.id, { variant_id: variantId, quantity: 1 }, auth)

  // 4. Set the email and the addresses. `use_shipping` bills the shipping address.
  let cart = await client.carts.update(
    created.id,
    {
      email: 'customer@example.com',
      shipping_address: {
        first_name: 'John',
        last_name: 'Doe',
        address1: '123 Main St',
        city: 'New York',
        postal_code: '10001',
        phone: '+1 555 123 4567',
        country_code: 'US',
        state_code: 'NY',
      },
      use_shipping: true,
    },
    auth,
  )

  // 5. Choose a delivery rate. The address creates the fulfillments, each with
  //    the rates it can be delivered at and its cheapest rate already
  //    selected. Send the rate the customer picks; here, the first one.
  for (const fulfillment of cart.fulfillments) {
    const rate = fulfillment.delivery_rates[0]
    if (!rate) continue
    cart = await client.carts.fulfillments.update(
      cart.id,
      fulfillment.id,
      { selected_delivery_rate_id: rate.id },
      auth,
    )
  }

  // 6. Pay, after delivery: the amount defaults to the cart total at this
  //    moment. A method that needs neither a session nor a source is paid
  //    directly; a gateway needs a payment session.
  const direct = cart.payment_methods.find((m) => !m.session_required && !m.source_required)
  if (direct) {
    await client.carts.payments.create(cart.id, { payment_method_id: direct.id }, auth)
    return { kind: 'placed', order: await placeOrder(cart.id, auth) }
  }

  const gateway = cart.payment_methods.find((m) => m.session_required)
  if (!gateway) {
    // A method that pays with a stored source, such as a saved card, needs
    // that source, which this example does not cover.
    throw new Error('No payment method here works without a stored payment source')
  }
  const session = await client.carts.paymentSessions.create(
    cart.id,
    { payment_method_id: gateway.id },
    auth,
  )
  // The browser confirms the payment with `session.external_data` (for
  // Stripe, its client secret), then calls back into `finishSessionCheckout`.
  return { kind: 'confirm_payment', cartId: cart.id, spreeToken: created.token, session }
}

// Called once the customer has confirmed the payment with the gateway.
export async function finishSessionCheckout(
  cartId: string,
  spreeToken: string,
  sessionId: string,
): Promise<Order | OrderGroup> {
  const auth = { spreeToken }
  // A declined payment answers normally, with `status: 'failed'`.
  const session = await client.carts.paymentSessions.complete(cartId, sessionId, {}, auth)
  if (session.status !== 'completed') throw new Error(`The payment is ${session.status}`)

  return placeOrder(cartId, auth)
}

// 7. Complete the cart, then read the order as a confirmation page does.
//    `cart.requirements` lists anything still missing before completion. The
//    answer is an order, or in a marketplace an order group holding one order
//    per seller. The same cart token still reads it; items and fulfillments are
//    always included, and amounts are decimal strings in the order's currency.
async function placeOrder(cartId: string, auth: RequestOptions): Promise<Order | OrderGroup> {
  const placed = await client.carts.complete(cartId, auth)
  const order = await client.orders.get(placed.id, {}, auth)
  if (isOrderGroup(order)) {
    console.log(order.number, order.total, order.orders.length)
  } else {
    console.log(order.number, order.total, order.payment_status)
  }
  return order
}
