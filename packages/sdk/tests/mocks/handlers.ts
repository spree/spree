import { HttpResponse, http } from 'msw'

const BASE_URL = 'https://demo.spreecommerce.org'
const API_PREFIX = `${BASE_URL}/api/v3/store`

// Reusable fixture data
export const fixtures = {
  product: {
    id: 'prod_1',
    name: 'Test Product',
    description: 'A test product',
    slug: 'test-product',
    price: { amount: '19.99', currency: 'USD', display: '$19.99' },
    purchasable: true,
    in_stock: true,
  },
  cart: {
    id: 'cart_1',
    number: 'R123456',
    state: 'cart',
    total: '0.00',
    item_total: '0.00',
    token: 'guest-order-token',
    checkout_steps: ['address', 'delivery', 'payment', 'confirm'],
    state_lock_version: 0,
    items: [],
    payment_methods: [],
  },
  order: {
    id: 'or_1',
    number: 'R123456',
    email: 'test@example.com',
    total: '0.00',
    item_total: '0.00',
    completed_at: '2026-03-01T00:00:00.000Z',
    fulfillment_status: 'shipped',
    payment_status: 'paid',
    items: [],
  },
  return: {
    id: 'ret_1',
    number: 'RET123456789',
    status: 'requested',
    order_id: 'or_1',
    refund_total: '19.99',
    display_refund_total: '$19.99',
    return_line_items: [],
  },
  claim: {
    id: 'claim_1',
    number: 'CLM123456789',
    status: 'open',
    reason_id: 'clr_1',
    order_id: 'or_1',
    refund_total: '19.99',
    display_refund_total: '$19.99',
    claim_line_items: [],
  },
  lineItem: {
    id: 'li_1',
    quantity: 2,
    currency: 'USD',
    price: '19.99',
    variant_id: 'var_1',
  },
  user: {
    id: 'user_1',
    email: 'test@example.com',
    first_name: 'Test',
    last_name: 'User',
    phone: null as string | null,
    accepts_email_marketing: false,
  },
  address: {
    id: 'addr_1',
    first_name: 'Test',
    last_name: 'User',
    address1: '123 Main St',
    city: 'New York',
    postal_code: '10001',
    country_code: 'US',
    state_abbr: 'NY',
  },
  category: {
    id: 'ctg_1',
    name: 'Clothing',
    permalink: 'clothing/shirts',
    position: 1,
  },
  collection: {
    id: 'coll_1',
    name: 'Summer Sale',
    permalink: 'summer-sale',
    position: 1,
    sort_order: 'best_selling',
  },
  country: {
    iso: 'US',
    iso3: 'USA',
    name: 'United States',
    states_required: true,
    zipcode_required: true,
  },
  market: {
    id: 'mkt_1',
    name: 'North America',
    currency: 'USD',
    default_locale: 'en',
    supported_locales: ['en', 'es'],
    tax_inclusive: false,
    default: true,
    countries: [
      {
        iso: 'US',
        iso3: 'USA',
        name: 'United States',
        states_required: true,
        zipcode_required: true,
      },
    ],
  },
  currency: {
    iso_code: 'USD',
    name: 'United States Dollar',
    symbol: '$',
  },
  locale: {
    code: 'en',
    name: 'English',
  },
  wishlist: {
    id: 'wl_1',
    name: 'My Wishlist',
    is_private: false,
    is_default: true,
  },
  wishlistItem: {
    id: 'wi_1',
    quantity: 1,
    variant_id: 'var_1',
  },
  newsletterSubscriber: {
    id: 'sub_1',
    email: 'subscriber@example.com',
    verified: false,
    verified_at: null as string | null,
    customer_id: null as string | null,
    created_at: '2026-01-01T00:00:00Z',
    updated_at: '2026-01-01T00:00:00Z',
  },
}

const paginationMeta = { page: 1, limit: 25, count: 1, pages: 1 }

export const handlers = [
  // Auth
  http.post(`${API_PREFIX}/auth/login`, () =>
    HttpResponse.json({ token: 'test-jwt-token', refresh_token: 'rt_login', user: fixtures.user }),
  ),

  http.post(`${API_PREFIX}/customers`, () =>
    HttpResponse.json({
      token: 'test-jwt-token',
      refresh_token: 'rt_register',
      user: fixtures.user,
    }),
  ),

  http.post(`${API_PREFIX}/auth/refresh`, () =>
    HttpResponse.json({
      token: 'refreshed-jwt-token',
      refresh_token: 'rt_refreshed',
      user: fixtures.user,
    }),
  ),

  http.post(`${API_PREFIX}/auth/logout`, () => new HttpResponse(null, { status: 204 })),

  // Products
  http.get(`${API_PREFIX}/products`, () =>
    HttpResponse.json({ data: [fixtures.product], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/products/filters`, () =>
    HttpResponse.json({
      filters: [],
      sort_options: [{ id: 'default', label: 'Default' }],
      default_sort: 'default',
      total_count: 1,
    }),
  ),

  http.get(`${API_PREFIX}/products/:id`, () => HttpResponse.json(fixtures.product)),

  // Categories
  http.get(`${API_PREFIX}/categories`, () =>
    HttpResponse.json({ data: [fixtures.category], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/categories/:id`, () => HttpResponse.json(fixtures.category)),

  // Collections
  http.get(`${API_PREFIX}/collections`, () =>
    HttpResponse.json({ data: [fixtures.collection], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/collections/:id/products`, () =>
    HttpResponse.json({ data: [fixtures.product], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/collections/:id`, () => HttpResponse.json(fixtures.collection)),

  // Countries
  http.get(`${API_PREFIX}/countries`, () => HttpResponse.json({ data: [fixtures.country] })),

  http.get(`${API_PREFIX}/countries/:iso`, () => HttpResponse.json(fixtures.country)),

  // Currencies
  http.get(`${API_PREFIX}/currencies`, () => HttpResponse.json({ data: [fixtures.currency] })),

  // Locales
  http.get(`${API_PREFIX}/locales`, () => HttpResponse.json({ data: [fixtures.locale] })),

  // Markets
  http.get(`${API_PREFIX}/markets`, () => HttpResponse.json({ data: [fixtures.market] })),

  http.get(`${API_PREFIX}/markets/resolve`, () => HttpResponse.json(fixtures.market)),

  http.get(`${API_PREFIX}/markets/:id/countries`, () =>
    HttpResponse.json({ data: [fixtures.country] }),
  ),

  http.get(`${API_PREFIX}/markets/:id/countries/:iso`, () => HttpResponse.json(fixtures.country)),

  http.get(`${API_PREFIX}/markets/:id`, () => HttpResponse.json(fixtures.market)),

  // Carts
  http.get(`${API_PREFIX}/carts`, () =>
    HttpResponse.json({
      data: [fixtures.cart],
      meta: {
        page: 1,
        limit: 25,
        count: 1,
        pages: 1,
        from: 1,
        to: 1,
        in: 1,
        previous: null,
        next: null,
      },
    }),
  ),

  http.post(`${API_PREFIX}/carts`, () =>
    HttpResponse.json({ ...fixtures.cart, token: 'new-cart-token' }),
  ),

  http.get(`${API_PREFIX}/carts/:cartId`, () => HttpResponse.json(fixtures.cart)),

  http.patch(`${API_PREFIX}/carts/:cartId`, () => HttpResponse.json(fixtures.cart)),

  http.delete(`${API_PREFIX}/carts/:cartId`, () => new HttpResponse(null, { status: 204 })),

  http.patch(`${API_PREFIX}/carts/:cartId/associate`, () => HttpResponse.json(fixtures.cart)),
  http.patch(`${API_PREFIX}/carts/:cartId/token`, () => HttpResponse.json(fixtures.cart)),

  http.post(`${API_PREFIX}/carts/:cartId/complete`, () => HttpResponse.json(fixtures.order)),

  // Carts > Items
  http.post(`${API_PREFIX}/carts/:cartId/items`, () => HttpResponse.json(fixtures.cart)),

  http.patch(`${API_PREFIX}/carts/:cartId/items/:id`, () => HttpResponse.json(fixtures.cart)),

  http.delete(`${API_PREFIX}/carts/:cartId/items/:id`, () => HttpResponse.json(fixtures.cart)),

  // Carts > Discount Codes
  http.post(`${API_PREFIX}/carts/:cartId/discount_codes`, () => HttpResponse.json(fixtures.cart)),

  http.delete(`${API_PREFIX}/carts/:cartId/discount_codes/:code`, () =>
    HttpResponse.json(fixtures.cart),
  ),

  // Carts > Gift Cards
  http.post(`${API_PREFIX}/carts/:cartId/gift_cards`, () => HttpResponse.json(fixtures.cart)),

  http.delete(`${API_PREFIX}/carts/:cartId/gift_cards/:id`, () => HttpResponse.json(fixtures.cart)),

  // Carts > Fulfillments
  http.patch(`${API_PREFIX}/carts/:cartId/fulfillments/:id`, () =>
    HttpResponse.json(fixtures.cart),
  ),

  // Carts > Payments
  http.post(`${API_PREFIX}/carts/:cartId/payments`, () =>
    HttpResponse.json(
      {
        id: 'py_2',
        payment_method_id: 'pm_2',
        state: 'checkout',
        response_code: null,
        number: 'P5678',
        amount: '19.99',
        display_amount: '$19.99',
        source_type: null,
        source_id: null,
        source: null,
        created_at: '2026-02-17T00:00:00.000Z',
        updated_at: '2026-02-17T00:00:00.000Z',
        payment_method: {
          id: 'pm_2',
          name: 'Check',
          description: null,
          type: 'Spree::PaymentMethod::Check',
          session_required: false,
        },
      },
      { status: 201 },
    ),
  ),

  // Carts > Payment Sessions
  http.post(`${API_PREFIX}/carts/:cartId/payment_sessions`, () =>
    HttpResponse.json(
      {
        id: 'ps_1',
        status: 'pending',
        amount: '99.99',
        currency: 'USD',
        external_id: 'bogus_abc123',
        external_data: { client_secret: 'bogus_secret_xyz' },
        expires_at: null,
        customer_external_id: null,
        payment_method_id: 'pm_1',
        order_id: 'order_1',
        created_at: '2026-02-13T00:00:00.000Z',
        updated_at: '2026-02-13T00:00:00.000Z',
        payment_method: {
          id: 'pm_1',
          name: 'Credit Card',
          description: null,
          type: 'Spree::Gateway::Bogus',
        },
      },
      { status: 201 },
    ),
  ),

  http.get(`${API_PREFIX}/carts/:cartId/payment_sessions/:id`, () =>
    HttpResponse.json({
      id: 'ps_1',
      status: 'pending',
      amount: '99.99',
      currency: 'USD',
      external_id: 'bogus_abc123',
      external_data: { client_secret: 'bogus_secret_xyz' },
      expires_at: null,
      customer_external_id: null,
      payment_method_id: 'pm_1',
      order_id: 'order_1',
      created_at: '2026-02-13T00:00:00.000Z',
      updated_at: '2026-02-13T00:00:00.000Z',
      payment_method: {
        id: 'pm_1',
        name: 'Credit Card',
        description: null,
        type: 'Spree::Gateway::Bogus',
      },
    }),
  ),

  http.patch(`${API_PREFIX}/carts/:cartId/payment_sessions/:id/complete`, () =>
    HttpResponse.json({
      id: 'ps_1',
      status: 'completed',
      amount: '99.99',
      currency: 'USD',
      external_id: 'bogus_abc123',
      external_data: { client_secret: 'bogus_secret_xyz' },
      expires_at: null,
      customer_external_id: null,
      payment_method_id: 'pm_1',
      order_id: 'order_1',
      created_at: '2026-02-13T00:00:00.000Z',
      updated_at: '2026-02-13T00:00:00.000Z',
      payment_method: {
        id: 'pm_1',
        name: 'Credit Card',
        description: null,
        type: 'Spree::Gateway::Bogus',
      },
    }),
  ),

  http.patch(`${API_PREFIX}/carts/:cartId/payment_sessions/:id`, () =>
    HttpResponse.json({
      id: 'ps_1',
      status: 'pending',
      amount: '50.00',
      currency: 'USD',
      external_id: 'bogus_abc123',
      external_data: { client_secret: 'bogus_secret_xyz' },
      expires_at: null,
      customer_external_id: null,
      payment_method_id: 'pm_1',
      order_id: 'order_1',
      created_at: '2026-02-13T00:00:00.000Z',
      updated_at: '2026-02-13T00:00:00.000Z',
      payment_method: {
        id: 'pm_1',
        name: 'Credit Card',
        description: null,
        type: 'Spree::Gateway::Bogus',
      },
    }),
  ),

  // Carts > Store Credits
  http.post(`${API_PREFIX}/carts/:cartId/store_credits`, () => HttpResponse.json(fixtures.cart)),

  http.delete(`${API_PREFIX}/carts/:cartId/store_credits`, () => HttpResponse.json(fixtures.cart)),

  // Orders (read-only, single lookup)
  http.get(`${API_PREFIX}/orders/:id`, () => HttpResponse.json(fixtures.order)),

  // Customer self-service returns and claims
  http.get(`${API_PREFIX}/orders/:orderId/returns`, () =>
    HttpResponse.json({
      data: [fixtures.return],
      meta: { page: 1, limit: 25, count: 1, pages: 1, from: 1, to: 1 },
    }),
  ),
  http.get(`${API_PREFIX}/orders/:orderId/returns/:id`, () => HttpResponse.json(fixtures.return)),
  http.post(`${API_PREFIX}/orders/:orderId/returns`, () =>
    HttpResponse.json(fixtures.return, { status: 201 }),
  ),
  http.get(`${API_PREFIX}/orders/:orderId/claims`, () =>
    HttpResponse.json({
      data: [fixtures.claim],
      meta: { page: 1, limit: 25, count: 1, pages: 1, from: 1, to: 1 },
    }),
  ),
  http.get(`${API_PREFIX}/orders/:orderId/claims/:id`, () => HttpResponse.json(fixtures.claim)),
  http.post(`${API_PREFIX}/orders/:orderId/claims`, () =>
    HttpResponse.json(fixtures.claim, { status: 201 }),
  ),

  // Customer
  http.get(`${API_PREFIX}/customers/me`, () => HttpResponse.json(fixtures.user)),

  http.patch(`${API_PREFIX}/customers/me`, () =>
    HttpResponse.json({ ...fixtures.user, first_name: 'Updated' }),
  ),

  // Customer > Orders
  http.get(`${API_PREFIX}/customers/me/orders`, () =>
    HttpResponse.json({ data: [fixtures.order], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/customers/me/orders/:id`, () => HttpResponse.json(fixtures.order)),

  // Customer > Addresses
  http.get(`${API_PREFIX}/customers/me/addresses`, () =>
    HttpResponse.json({ data: [fixtures.address], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/customers/me/addresses/:id`, () => HttpResponse.json(fixtures.address)),

  http.post(`${API_PREFIX}/customers/me/addresses`, () => HttpResponse.json(fixtures.address)),

  http.patch(`${API_PREFIX}/customers/me/addresses/:id`, () =>
    HttpResponse.json({ ...fixtures.address, city: 'Updated City' }),
  ),

  http.delete(
    `${API_PREFIX}/customers/me/addresses/:id`,
    () => new HttpResponse(null, { status: 204 }),
  ),

  // Customer > Credit Cards
  http.get(`${API_PREFIX}/customers/me/credit_cards`, () =>
    HttpResponse.json({ data: [], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/customers/me/credit_cards/:id`, () =>
    HttpResponse.json({ id: 'cc_1', last4: '1234' }),
  ),

  http.delete(
    `${API_PREFIX}/customers/me/credit_cards/:id`,
    () => new HttpResponse(null, { status: 204 }),
  ),

  // Customer > Gift Cards
  http.get(`${API_PREFIX}/customers/me/gift_cards`, () =>
    HttpResponse.json({ data: [], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/customers/me/gift_cards/:id`, () =>
    HttpResponse.json({ id: 'gc_1', code: 'GIFT123', balance: '50.00' }),
  ),

  // Customer > Store Credits
  http.get(`${API_PREFIX}/customers/me/store_credits`, () =>
    HttpResponse.json({
      data: [
        {
          id: 'credit_1',
          amount: '100.00',
          amount_used: '25.00',
          amount_remaining: '75.00',
          display_amount: '$100.00',
          display_amount_used: '$25.00',
          display_amount_remaining: '$75.00',
          currency: 'USD',
        },
      ],
      meta: paginationMeta,
    }),
  ),

  http.get(`${API_PREFIX}/customers/me/store_credits/:id`, () =>
    HttpResponse.json({
      id: 'credit_1',
      amount: '100.00',
      amount_used: '25.00',
      amount_remaining: '75.00',
      display_amount: '$100.00',
      display_amount_used: '$25.00',
      display_amount_remaining: '$75.00',
      currency: 'USD',
    }),
  ),

  // Customer > Payment Setup Sessions
  http.post(`${API_PREFIX}/customers/me/payment_setup_sessions`, () =>
    HttpResponse.json(
      {
        id: 'pss_1',
        status: 'pending',
        external_id: 'seti_abc123',
        external_client_secret: 'seti_secret_xyz',
        external_data: { client_secret: 'seti_secret_xyz' },
        payment_method_id: 'pm_1',
        payment_source_id: null,
        payment_source_type: null,
        customer_id: 'user_1',
        created_at: '2026-02-18T00:00:00.000Z',
        updated_at: '2026-02-18T00:00:00.000Z',
        payment_method: {
          id: 'pm_1',
          name: 'Credit Card',
          description: null,
          type: 'Spree::Gateway::Bogus',
        },
      },
      { status: 201 },
    ),
  ),

  http.get(`${API_PREFIX}/customers/me/payment_setup_sessions/:id`, () =>
    HttpResponse.json({
      id: 'pss_1',
      status: 'pending',
      external_id: 'seti_abc123',
      external_client_secret: 'seti_secret_xyz',
      external_data: { client_secret: 'seti_secret_xyz' },
      payment_method_id: 'pm_1',
      payment_source_id: null,
      payment_source_type: null,
      customer_id: 'user_1',
      created_at: '2026-02-18T00:00:00.000Z',
      updated_at: '2026-02-18T00:00:00.000Z',
      payment_method: {
        id: 'pm_1',
        name: 'Credit Card',
        description: null,
        type: 'Spree::Gateway::Bogus',
      },
    }),
  ),

  http.patch(`${API_PREFIX}/customers/me/payment_setup_sessions/:id/complete`, () =>
    HttpResponse.json({
      id: 'pss_1',
      status: 'completed',
      external_id: 'seti_abc123',
      external_client_secret: 'seti_secret_xyz',
      external_data: { client_secret: 'seti_secret_xyz' },
      payment_method_id: 'pm_1',
      payment_source_id: 'cc_1',
      payment_source_type: 'Spree::CreditCard',
      customer_id: 'user_1',
      created_at: '2026-02-18T00:00:00.000Z',
      updated_at: '2026-02-18T00:00:00.000Z',
      payment_method: {
        id: 'pm_1',
        name: 'Credit Card',
        description: null,
        type: 'Spree::Gateway::Bogus',
      },
    }),
  ),

  // Password Resets
  http.post(`${API_PREFIX}/password_resets`, () =>
    HttpResponse.json(
      {
        message: 'If an account exists for that email, password reset instructions have been sent.',
      },
      { status: 202 },
    ),
  ),

  http.patch(`${API_PREFIX}/password_resets/:token`, () =>
    HttpResponse.json({ token: 'new-jwt-token', user: fixtures.user }),
  ),

  // Store — answers in the requested locale so client locale wiring is testable
  http.get(`${API_PREFIX}/store`, ({ request }) => {
    const german = request.headers.get('X-Spree-Locale') === 'de'
    return HttpResponse.json({
      id: 'store_1',
      name: 'Coffee Shop',
      seo_title: german ? 'Kaffeeladen' : 'Coffee Shop',
      meta_description: german ? null : 'Freshly roasted coffee',
    })
  }),

  // Channel — echoes the X-Spree-Channel header so client channel wiring is testable
  http.get(`${API_PREFIX}/channel`, ({ request }) => {
    if (request.headers.get('X-Spree-Channel') === 'wholesale') {
      return HttpResponse.json({
        id: 'ch_2',
        name: 'Wholesale',
        code: 'wholesale',
        active: true,
        default: false,
        storefront_access: 'login_required',
        guest_checkout: false,
      })
    }
    return HttpResponse.json({
      id: 'ch_1',
      name: 'Online Store',
      code: 'online',
      active: true,
      default: true,
      storefront_access: 'public',
      guest_checkout: true,
    })
  }),

  // Payment methods for AI agents
  http.get(`${API_PREFIX}/agent_payment_methods`, () =>
    HttpResponse.json({
      data: [
        {
          id: 'pm_1',
          name: 'Card',
          agent_payment_handlers: [
            {
              name: 'com.example.payments',
              id: 'example_pm_1',
              version: '2026-08-25',
              instruments: [{ type: 'card' }],
            },
          ],
        },
      ],
    }),
  ),

  // Policies
  http.get(`${API_PREFIX}/policies`, () =>
    HttpResponse.json({
      data: [
        {
          id: 'pol_1',
          name: 'Return Policy',
          slug: 'return-policy',
          body: 'Return within 30 days.',
          body_html: '<p>Return within 30 days.</p>',
          created_at: '2026-01-01T00:00:00Z',
          updated_at: '2026-01-01T00:00:00Z',
        },
        {
          id: 'pol_2',
          name: 'Privacy Policy',
          slug: 'privacy-policy',
          body: 'We respect your privacy.',
          body_html: '<p>We respect your privacy.</p>',
          created_at: '2026-01-01T00:00:00Z',
          updated_at: '2026-01-01T00:00:00Z',
        },
      ],
    }),
  ),

  http.get(`${API_PREFIX}/policies/:id`, () =>
    HttpResponse.json({
      id: 'pol_1',
      name: 'Return Policy',
      slug: 'return-policy',
      body: 'Return within 30 days.',
      body_html: '<p>Return within 30 days.</p>',
      created_at: '2026-01-01T00:00:00Z',
      updated_at: '2026-01-01T00:00:00Z',
    }),
  ),

  // Custom fields shoppers fill in
  http.get(`${API_PREFIX}/custom_field_definitions`, ({ request }) => {
    const resourceType = new URL(request.url).searchParams.get('q[resource_type_eq]')
    const definitions = [
      {
        id: 'cfdef_1',
        namespace: 'checkout',
        key: 'delivery_date',
        full_key: 'checkout.delivery_date',
        label: 'Delivery date',
        field_type: 'date',
        resource_type: 'order',
        validations: {
          required: true,
          min: null,
          max: null,
          regex: null,
          multiple: false,
          choices: [],
        },
      },
      {
        id: 'cfdef_2',
        namespace: 'profile',
        key: 'gender',
        full_key: 'profile.gender',
        label: 'Gender',
        field_type: 'choice',
        resource_type: 'customer',
        validations: {
          required: false,
          min: null,
          max: null,
          regex: null,
          multiple: false,
          choices: [{ value: 'female', label: 'Female' }],
        },
      },
    ]
    const data = definitions.filter(
      (definition) => !resourceType || definition.resource_type === resourceType,
    )
    return HttpResponse.json({ data, meta: { ...paginationMeta, count: data.length } })
  }),

  // Wishlists
  http.get(`${API_PREFIX}/wishlists`, () =>
    HttpResponse.json({ data: [fixtures.wishlist], meta: paginationMeta }),
  ),

  http.get(`${API_PREFIX}/wishlists/:id`, () => HttpResponse.json(fixtures.wishlist)),

  http.post(`${API_PREFIX}/wishlists`, () => HttpResponse.json(fixtures.wishlist)),

  http.patch(`${API_PREFIX}/wishlists/:id`, () =>
    HttpResponse.json({ ...fixtures.wishlist, name: 'Updated Wishlist' }),
  ),

  http.delete(`${API_PREFIX}/wishlists/:id`, () => new HttpResponse(null, { status: 204 })),

  // Wishlist Items
  http.post(`${API_PREFIX}/wishlists/:wishlistId/items`, () =>
    HttpResponse.json(fixtures.wishlistItem),
  ),

  http.patch(`${API_PREFIX}/wishlists/:wishlistId/items/:id`, () =>
    HttpResponse.json({ ...fixtures.wishlistItem, quantity: 3 }),
  ),

  http.delete(
    `${API_PREFIX}/wishlists/:wishlistId/items/:id`,
    () => new HttpResponse(null, { status: 204 }),
  ),

  // Newsletter Subscribers
  http.post(`${API_PREFIX}/newsletter_subscribers`, () =>
    HttpResponse.json(fixtures.newsletterSubscriber, { status: 201 }),
  ),

  http.post(`${API_PREFIX}/newsletter_subscribers/verify`, () =>
    HttpResponse.json({
      ...fixtures.newsletterSubscriber,
      verified: true,
      verified_at: '2026-01-02T00:00:00Z',
    }),
  ),

  http.post(
    `${API_PREFIX}/newsletter_subscribers/request_unsubscribe`,
    () => new HttpResponse(null, { status: 202 }),
  ),

  http.delete(
    `${API_PREFIX}/newsletter_subscribers/:id`,
    () => new HttpResponse(null, { status: 204 }),
  ),
]
