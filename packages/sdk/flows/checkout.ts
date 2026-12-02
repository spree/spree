// A guest checkout from an empty cart to a placed order, in the order a
// storefront makes the calls. Each call is a real `@spree/sdk` method; replace
// the base URL, the key and the addresses with your own.
import { createClient, isOrderGroup, SpreeError } from '@spree/sdk'

const client = createClient({
  baseUrl: 'https://your-store.com',
  publishableKey: 'pk_xxx',
})

try {
  // 1. Pick something to buy. A product lists the variant to add by default.
  const { data: products } = await client.products.list({ limit: 1 })
  const variantId = products[0].default_variant_id

  // 2. Create a cart. Its `token` authorizes every later call on this guest
  //    cart, sent as `spreeToken`. A signed-in customer sends `token` (JWT).
  const created = await client.carts.create()
  const auth = { spreeToken: created.token }

  // 3. Add an item. Cart calls answer with the whole updated cart.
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

  // 5. Choose a delivery rate for every fulfillment. The address creates the
  //    fulfillments, each with the rates it can be delivered at.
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

  // 6. Pay. A method with `session_required: false` (check, cash on delivery)
  //    takes a payment directly. A gateway such as Stripe needs a payment
  //    session: the storefront confirms it in the browser with the data in
  //    `session.external_data`, then completes it.
  const method = cart.payment_methods.find((m) => !m.session_required) ?? cart.payment_methods[0]
  if (method.session_required) {
    const session = await client.carts.paymentSessions.create(
      cart.id,
      { payment_method_id: method.id },
      auth,
    )
    await client.carts.paymentSessions.complete(cart.id, session.id, {}, auth)
  } else {
    await client.carts.payments.create(cart.id, { payment_method_id: method.id }, auth)
  }

  // 7. Complete the cart. `cart.requirements` lists anything still missing.
  //    The answer is an order, or in a marketplace an order group holding
  //    one order per seller.
  const placed = await client.carts.complete(cart.id, auth)

  // 8. Read the order. The same cart token still reads it; amounts are
  //    decimal strings in the order's currency.
  const order = await client.orders.get(placed.id, { expand: ['items', 'fulfillments'] }, auth)
  if (isOrderGroup(order)) {
    console.log(order.number, order.total, order.orders.length)
  } else {
    console.log(order.number, order.total, order.payment_status)
  }
} catch (error) {
  // Every failed request throws a SpreeError with a stable `code`.
  if (error instanceof SpreeError) console.error(error.status, error.code, error.details)
  throw error
}
