import { writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import {
  FIXTURE_BOGUS_CAPTURE_ID,
  FIXTURE_BOGUS_GATEWAY,
  FIXTURE_BOGUS_ORDER_EMAIL,
  FIXTURE_BOGUS_TRANSACTION_ID,
  FIXTURE_BULK_CATEGORY,
  FIXTURE_BULK_CATEGORY_PERMALINK,
  FIXTURE_BULK_CHANNEL_CODE,
  FIXTURE_BULK_CHANNEL_NAME,
  FIXTURE_BULK_PRODUCT_A,
  FIXTURE_BULK_PRODUCT_B,
  FIXTURE_BULK_PRODUCT_C,
  FIXTURE_BULK_PRODUCT_D,
  FIXTURE_BULK_PRODUCT_E,
  FIXTURE_BULK_PRODUCT_F,
  FIXTURE_BULK_PRODUCT_G,
  FIXTURE_BULK_PRODUCT_H,
  FIXTURE_BULK_PRODUCT_I,
  FIXTURE_BULK_PRODUCT_J,
  FIXTURE_BULK_PRODUCT_K,
  FIXTURE_BULK_PRODUCT_L,
  FIXTURE_BULK_PRODUCT_M,
  FIXTURE_BULK_PRODUCT_N,
  FIXTURE_INVENTORY_PRODUCT,
  FIXTURE_INVENTORY_RESERVED,
  FIXTURE_INVENTORY_SKU,
  FIXTURE_LEDGER_ENGRAVED_PRODUCT,
  FIXTURE_LEDGER_ENGRAVING,
  FIXTURE_LEDGER_GIFT_MESSAGE,
  FIXTURE_LEDGER_INTERNAL_NOTE,
  FIXTURE_LEDGER_OWED_AMOUNT,
  FIXTURE_LEDGER_PAYOUT_AMOUNT,
  FIXTURE_LEDGER_PRODUCT_IN_REVIEW,
  FIXTURE_LEDGER_RETURNS_LOCATION,
  FIXTURE_LEDGER_SELLER,
  FIXTURE_LEDGER_STREET,
  FIXTURE_PANEL_SELLER,
  FIXTURE_POSTAL_ONLY_ORDER_EMAIL,
  FIXTURE_PROMO_CUSTOMER_EMAIL,
  FIXTURE_PROMO_CUSTOMER_FIRST_NAME,
  FIXTURE_PROMO_CUSTOMER_FULL_NAME,
  FIXTURE_PROMO_CUSTOMER_GROUP,
  FIXTURE_PROMO_PRODUCT,
  FIXTURE_PROMO_SKU,
  FIXTURE_PROMO_TAXON,
  FIXTURE_PROMO_TAXON_PERMALINK,
  FIXTURE_SELLER_PASSWORD,
  FIXTURE_SELLER_USER_EMAIL,
  FIXTURE_SELLER_WRITER_EMAIL,
  FIXTURE_SUPPLIER,
  FIXTURE_TRANSFER_DESTINATION,
  FIXTURE_TRANSFER_PRODUCT,
  FIXTURE_TRANSFER_SKU,
  FIXTURE_TRANSFER_SOURCE,
} from './helpers'
import {
  AGENT_STOREFRONTS_INITIALIZER,
  ASYNC_JOBS_INITIALIZER,
  CREDENTIALS_FILE,
  IDEMPOTENCY_CACHE_INITIALIZER,
  QUIET_SERVER_INITIALIZER,
  RAILS_PID_FILE,
  SLOT_PROBES_INITIALIZER,
  TEST_INTEGRATION_INITIALIZER,
} from './paths'
import { API_GEM_DIR, rmIfExists, runRailsBootstrap, startRails } from './rails'

const PORT = process.env.E2E_RAILS_PORT || '3010'
// A database of its own, so the seeded data left behind after a run never
// reaches the API gem's RSpec suite, which shares the dummy app.
const TEST_SQLITE = resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')

const RAILS_ENV = {
  ...process.env,
  RAILS_ENV: 'test',
  PORT,
  DASHBOARD_E2E: '1',
  DATABASE_URL: `sqlite3:${TEST_SQLITE}`,
}

// Customer's last name is derived from the full name so the seeder and the
// matching `full_name` assertion in promotions.spec stay in sync.
const FIXTURE_PROMO_CUSTOMER_LAST_NAME = FIXTURE_PROMO_CUSTOMER_FULL_NAME.replace(
  `${FIXTURE_PROMO_CUSTOMER_FIRST_NAME} `,
  '',
)

const BOOTSTRAP_RUBY = [
  "load Rails.root.join('db', 'schema.rb').to_s",
  'Spree::Seeds::All.call',
  'require "json"',
  's = Spree::Store.default',
  'admin = Spree.admin_user_class.first || Spree.admin_user_class.create!(email: "admin@example.com", password: "spree123", password_confirmation: "spree123")',
  'admin.update!(password: "spree123", password_confirmation: "spree123")',
  's.add_user(admin, Spree::Role.default_admin_role(s)) unless s.role_users.exists?(user: admin)',
  // The company invoices are issued as. A merchant adds it from Getting
  // Started; the invoice specs need it complete before they generate.
  `s.default_business_entity || s.create_default_business_entity!(name: 'E2E Trading Inc.', address: { address1: '548 Market Street', city: 'San Francisco', state_abbr: 'CA', postal_code: '94104', country_code: 'US' })`,
  // Idempotent fixtures for promotion rule/action editor specs. Customer
  // groups have no admin UI yet, so this is the only path to seed one.
  // Looked up by permalink, not name: category names are not unique, so a name
  // lookup could match an unrelated (or child) category.
  `category = s.categories.where(permalink: '${FIXTURE_PROMO_TAXON_PERMALINK}').first_or_create!(name: '${FIXTURE_PROMO_TAXON}', parent: nil)`,
  `product = Spree::Product.where(name: '${FIXTURE_PROMO_PRODUCT}').first_or_create!(store: s, status: 'active')`,
  `product.default_variant.set_price(s.default_currency, 19.99)`,
  // Published on the default channel, so the new-order item search — which
  // lists only what the order's channel sells — offers it.
  `Spree::ProductPublication.find_or_create_by!(product: product, channel: s.default_channel)`,
  `product.default_variant.update!(sku: '${FIXTURE_PROMO_SKU}') if product.default_variant.sku != '${FIXTURE_PROMO_SKU}'`,
  `product.categories << category unless product.categories.include?(category)`,
  // Stock the promo product on the store's default stock location so
  // order-creation tests can add it to a draft order without the
  // +"Quantity not available"+ validation kicking in.
  `default_location = s.default_stock_location`,
  `product.variants.each { |v| default_location.stock_levels.where(variant: v).first_or_create!.update!(count_on_hand: 100, backorderable: true) }`,
  // Disjoint product fixtures for products-bulk.spec.ts. Each test owns its
  // own pair (A/B → status, C/D → categories, E/F → tags, G/H → delete,
  // I → row-action clone/delete) so the serial suite can mutate them in any
  // order without poisoning siblings. All start `active` so the status spec
  // sees a clean transition.
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_A}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_B}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_C}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_D}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_E}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_F}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_G}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_H}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_I}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_J}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_K}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_L}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_M}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  `Spree::Product.where(name: '${FIXTURE_BULK_PRODUCT_N}').first_or_create!(store: s, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 9.99); p.update!(status: 'active') }`,
  // Second channel beyond the seeded default; the channels bulk-action
  // and filter specs need a non-default channel to add/remove against.
  `bulk_channel = s.channels.where(code: '${FIXTURE_BULK_CHANNEL_CODE}').first_or_create!(name: '${FIXTURE_BULK_CHANNEL_NAME}')`,
  // Pre-list M/N on the bulk channel so the remove-from-channels test
  // has something to undo.
  `bulk_channel.add_products([Spree::Product.find_by(name: '${FIXTURE_BULK_PRODUCT_M}').id, Spree::Product.find_by(name: '${FIXTURE_BULK_PRODUCT_N}').id])`,
  // Category used by the bulk-add-to-categories test, found by permalink for the
  // same reason as the promo category above.
  `s.categories.where(permalink: '${FIXTURE_BULK_CATEGORY_PERMALINK}').first_or_create!(name: '${FIXTURE_BULK_CATEGORY}', parent: nil)`,
  `Spree.customer_class.where(email: '${FIXTURE_PROMO_CUSTOMER_EMAIL}').first_or_create! { |u| u.password = 'customer123'; u.password_confirmation = 'customer123'; u.first_name = '${FIXTURE_PROMO_CUSTOMER_FIRST_NAME}'; u.last_name = '${FIXTURE_PROMO_CUSTOMER_LAST_NAME}'; u.email_confirmed_at = Time.current }`,
  `s.customer_groups.where(name: '${FIXTURE_PROMO_CUSTOMER_GROUP}').first_or_create!`,
  // Make the store multi-currency so the money-entry forms (store credit,
  // refunds, manual prices) offer EUR alongside the USD default. Markets own
  // currency + locale (the legacy Store#supported_currencies column is dead),
  // and in markets mode the supported-currency list is exactly the markets'
  // currencies. The store already has a default US/USD market via
  // Store#ensure_default_market, so we add a EUR market here, anchored to
  // Germany. `MarketCountry#country_unique_per_store` forbids reusing a
  // country across markets — the markets specs draw from other EU countries
  // (see the note atop markets.spec.ts).
  // Fail fast (find_by_iso!) if Germany can't be resolved — a missing EUR
  // market would otherwise surface later as opaque multi-currency failures.
  `germany = Spree::Country.find_by_iso!('DE')`,
  `s.markets.find_or_create_by!(name: 'Europe') { |m| m.currency = 'EUR'; m.default_locale = 'de'; m.countries = [germany] } unless s.markets.exists?(currency: 'EUR')`,
  // An order's locale has to be one its market offers, so the orders list can
  // show a German-language order in the default US market.
  `s.default_market.update!(supported_locales: s.default_market.supported_locales_list | ['de']) unless s.default_market.supported_locales_list.include?('de')`,
  // A seller with one settled earning and one payout still owed, so the
  // marketplace ledger screens have rows to read and a settlement to mark
  // paid. Written directly: both are produced by fulfilment and the payout
  // sweep, neither of which an E2E run can reach.
  `ledger_seller = s.sellers.where(name: '${FIXTURE_LEDGER_SELLER}').first_or_create! { |v| v.status = 'approved' }`,
  `ledger_payout = ledger_seller.seller_payouts.where(amount: ${FIXTURE_LEDGER_PAYOUT_AMOUNT}).first_or_create!(store: s, currency: s.default_currency, provider: Spree::PayoutProvider::System.provider_key, status: 'pending')`,
  `ledger_seller.seller_payouts.where(amount: ${FIXTURE_LEDGER_OWED_AMOUNT}).first_or_create!(store: s, currency: s.default_currency, provider: Spree::PayoutProvider::System.provider_key, status: 'pending')`,
  `ledger_order = s.orders.where(seller: ledger_seller).first || Spree::Order.create!(store: s, seller: ledger_seller, currency: s.default_currency, email: 'e2e-ledger@example.com', status: 'placed', completed_at: Time.current)`,
  `ledger_order.ship_address || Spree::Address.create!(firstname: 'Ada', lastname: 'Ledger', address1: '${FIXTURE_LEDGER_STREET}', city: 'Albany', zipcode: '12207', country_code: 'US', state_code: 'NY', phone: '5555555555').tap { |a| ledger_order.update_columns(ship_address_id: a.id, bill_address_id: a.id) }`,
  // What the buyer filled in at checkout, which the seller reads on the
  // order, beside an admin-only field the seller must not see.
  `gift_message = s.custom_field_definitions.where(resource_type: 'Spree::Order', namespace: 'e2e_checkout', key: 'gift_message').first_or_create!(label: 'Gift message', storefront_visible: true, storefront_writable: true)`,
  `ledger_order.set_custom_field(gift_message, '${FIXTURE_LEDGER_GIFT_MESSAGE}')`,
  `fraud_review = s.custom_field_definitions.where(resource_type: 'Spree::Order', namespace: 'e2e_internal', key: 'fraud_review').first_or_create!(label: 'Fraud review')`,
  `ledger_order.set_custom_field(fraud_review, '${FIXTURE_LEDGER_INTERNAL_NOTE}')`,
  // A parcel holding one line the buyer engraved, which the seller reads
  // under the line. Written directly, as the order above is: a seller's
  // order only comes out of a split checkout.
  `ledger_engraving = s.custom_field_definitions.where(resource_type: 'Spree::LineItem', namespace: 'e2e_lines', key: 'engraving').first_or_create!(label: 'Engraving', storefront_visible: true, storefront_writable: true)`,
  `ledger_variant = Spree::Product.where(name: '${FIXTURE_LEDGER_ENGRAVED_PRODUCT}').first_or_create!(store: s, seller: ledger_seller, status: 'active').tap { |p| p.default_variant.set_price(s.default_currency, 10) }.default_variant`,
  `ledger_parcel = ledger_order.fulfillments.first || ledger_order.fulfillments.new(stock_location: s.stock_locations.first).tap { |f| f.save!(validate: false) }`,
  `ledger_line = ledger_order.line_items.first || ledger_order.line_items.new(variant: ledger_variant, quantity: 1, price: 10, currency: s.default_currency, seller: ledger_seller, target_fulfillment: ledger_parcel).tap { |li| li.save!(validate: false) }`,
  `ledger_line.set_custom_field(ledger_engraving, '${FIXTURE_LEDGER_ENGRAVING}')`,
  `ledger_parcel.fulfillment_items.exists? || ledger_parcel.fulfillment_items.create!(variant: ledger_variant, line_item: ledger_line, order: ledger_order, quantity: 1, status: 'on_hand')`,
  `ledger_seller.seller_transfers.first_or_create!(store: s, order: ledger_order, payout: ledger_payout, amount: ${FIXTURE_LEDGER_PAYOUT_AMOUNT}, currency: s.default_currency, kind: 'earning', provider: Spree::PayoutProvider::System.provider_key, status: 'completed')`,
  // In review on every run: a spec approves it, and update_columns skips the
  // review workflow that would otherwise be the only way back.
  `Spree::Product.where(name: '${FIXTURE_LEDGER_PRODUCT_IN_REVIEW}').first_or_create!(store: s, seller: ledger_seller, status: 'draft').tap { |p| p.default_variant.set_price(s.default_currency, 25); p.update_columns(status: 'proposed') }`,
  // Where the ledger seller takes returns: a postable location, so the
  // seller page shows a returns address and links to the location behind it.
  `ledger_seller.stock_locations.where(name: '${FIXTURE_LEDGER_RETURNS_LOCATION}').first_or_create!(store: s, active: true, returns_enabled: true, address1: '1 Returns Way', city: 'Albany', zipcode: '12207', country_code: 'US', state_code: 'NY')`,
  // Seller panel accounts. One runs the ledger seller, whose sale and payouts
  // give the read-only panel screens something to show; the other runs a
  // seller of its own that the specs editing a profile, policy or team may
  // change freely. One seller each, so neither lands on the seller picker.
  `seller_user = Spree.admin_user_class.where(email: '${FIXTURE_SELLER_USER_EMAIL}').first_or_create! { |u| u.password = '${FIXTURE_SELLER_PASSWORD}'; u.password_confirmation = '${FIXTURE_SELLER_PASSWORD}'; u.first_name = 'Lee'; u.last_name = 'Ledger' }`,
  'ledger_seller.add_user(seller_user)',
  `panel_seller = s.sellers.where(name: '${FIXTURE_PANEL_SELLER}').first_or_create!`,
  `seller_writer = Spree.admin_user_class.where(email: '${FIXTURE_SELLER_WRITER_EMAIL}').first_or_create! { |u| u.password = '${FIXTURE_SELLER_PASSWORD}'; u.password_confirmation = '${FIXTURE_SELLER_PASSWORD}'; u.first_name = 'Pat'; u.last_name = 'Panel' }`,
  'panel_seller.add_user(seller_writer)',
  // Inventory operations: a second warehouse to transfer into, a stocked
  // product to send, and a supplier to order from. A transfer cannot be
  // created from its own screens without two warehouses.
  `transfer_source = s.stock_locations.where(name: '${FIXTURE_TRANSFER_SOURCE}').first_or_create!(active: true)`,
  `transfer_destination = s.stock_locations.where(name: '${FIXTURE_TRANSFER_DESTINATION}').first_or_create!(active: true)`,
  `transfer_product = Spree::Product.where(name: '${FIXTURE_TRANSFER_PRODUCT}').first_or_create!(store: s, status: 'active')`,
  `transfer_product.default_variant.update!(sku: '${FIXTURE_TRANSFER_SKU}')`,
  `transfer_product.default_variant.set_price(s.default_currency, 24.99)`,
  // Deep enough that the serial suite can ship from it repeatedly.
  'transfer_source.stock_levels.where(variant: transfer_product.default_variant).first_or_create!.update!(count_on_hand: 5000)',
  `s.suppliers.where(name: '${FIXTURE_SUPPLIER}').first_or_create!(email: 'e2e@supplier.test')`,
  // The Inventory page: its own SKU, stocked at the source so a transfer can
  // leave, and held by one checkout at the destination. The hold is a
  // reservation row written directly — the row keeps the level's counter
  // itself — because a real checkout needs reservations switched on
  // store-wide, which the order specs must not inherit.
  `inventory_product = Spree::Product.where(name: '${FIXTURE_INVENTORY_PRODUCT}').first_or_create!(store: s, status: 'active')`,
  `inventory_product.default_variant.update!(sku: '${FIXTURE_INVENTORY_SKU}')`,
  `inventory_product.default_variant.set_price(s.default_currency, 19.99)`,
  'transfer_source.stock_levels.where(variant: inventory_product.default_variant).first_or_create!.update!(count_on_hand: 500)',
  'inventory_level = transfer_destination.stock_levels.where(variant: inventory_product.default_variant).first_or_create!',
  `unless inventory_level.stock_reservations.exists?; inventory_cart = Spree::Cart.create!(store: s, currency: s.default_currency, email: 'e2e-inventory@example.com'); inventory_line = inventory_cart.line_items.create!(variant: inventory_product.default_variant, quantity: ${FIXTURE_INVENTORY_RESERVED}); inventory_level.stock_reservations.create!(cart: inventory_cart, line_item: inventory_line, quantity: ${FIXTURE_INVENTORY_RESERVED}, expires_at: 10.years.from_now); end`,
  // A store whose market writes a comma decimal (Dutch) and prices in EUR: the
  // server reads every request in the market's language, so this is where a
  // price is misread if anything parses money by locale. Its name sorts after
  // the default store's, so signing in still opens the default store first, and
  // its dashboard stays in English so the specs' labels match.
  `comma_store = Spree::Store.find_by(code: 'e2e-nl') || Spree::Store.create!(code: 'e2e-nl', name: 'Winkel', url: 'nl.example.com', mail_from_address: 'no-reply@example.com', preferred_admin_locale: 'en')`,
  'Spree::Seeds::StoreResources.call(store: comma_store); Spree::Stores::ProvisionDefaults.call(store: comma_store, country: Spree::Country.find_by_iso!("NL"), locale: "nl", currency: "EUR") unless comma_store.stock_locations.exists?',
  // A second market in USD, so the store sells in a currency written with a
  // period as well as its own.
  `comma_store.markets.find_or_create_by!(name: 'United States') { |m| m.currency = 'USD'; m.default_locale = 'en'; m.countries = [Spree::Country.find_by_iso!('US')] } unless comma_store.markets.exists?(currency: 'USD')`,
  'comma_store.add_user(admin, Spree::Role.default_admin_role(comma_store)) unless comma_store.role_users.exists?(user: admin)',
  // A card payment the Bogus gateway has charged, so its page at the gateway's
  // dashboard has an address, and whose card failed both of the issuer's
  // checks. On this store because the payment method specs install Bogus on the
  // default one, and a store holds each provider once. Written directly:
  // charging a card needs a full checkout.
  `comma_bogus = comma_store.payment_methods.where(type: 'Spree::Gateway::Bogus').first_or_create!(name: '${FIXTURE_BOGUS_GATEWAY}', active: true, storefront_visible: false)`,
  `gateway_order = comma_store.orders.find_by(email: '${FIXTURE_BOGUS_ORDER_EMAIL}') || Spree::Order.create!(store: comma_store, currency: 'EUR', email: '${FIXTURE_BOGUS_ORDER_EMAIL}', status: 'placed', completed_at: Time.current, total: 10)`,
  "gateway_card = Spree::CreditCard.where(payment_method: comma_bogus, gateway_customer_profile_id: 'BGS-E2E').first_or_create!(number: '4111111111111111', verification_value: '123', month: 12, year: 1.year.from_now.year, name: 'E2E Customer', cc_type: 'visa')",
  `gateway_order.payments.create!(payment_method: comma_bogus, source: gateway_card, amount: 10, status: 'completed', response_code: '${FIXTURE_BOGUS_TRANSACTION_ID}', avs_response: 'N', cvv_response_code: 'N', cvv_response_message: 'CVV does not match').capture_events.create!(amount: 10, transaction_id: '${FIXTURE_BOGUS_CAPTURE_ID}') unless gateway_order.payments.exists?`,
  // A card payment whose postal code matched and whose street the issuer did
  // not check (AVS P), as a card form that collects only the postal code gets.
  `postal_order = comma_store.orders.find_by(email: '${FIXTURE_POSTAL_ONLY_ORDER_EMAIL}') || Spree::Order.create!(store: comma_store, currency: 'EUR', email: '${FIXTURE_POSTAL_ONLY_ORDER_EMAIL}', status: 'placed', completed_at: Time.current, total: 10)`,
  `postal_order.payments.create!(payment_method: comma_bogus, source: gateway_card, amount: 10, status: 'completed', response_code: 'BGS-E2E-POSTAL', avs_response: 'P', cvv_response_code: 'M') unless postal_order.payments.exists?`,
  // The same gateway answers captures, voids and refunds as requested, the
  // way a provider that reports their outcome by webhook does; the payment
  // above is already captured, so it is unaffected.
  'comma_bogus.update!(preferred_requested_mode: true) unless comma_bogus.preferred_requested_mode',
  'port = ENV.fetch("PORT", 3010)',
  'puts JSON.generate(api_url: "http://localhost:#{port}", admin_email: admin.email, admin_password: "spree123", store_id: s.prefixed_id, store_name: s.name, comma_store_id: comma_store.prefixed_id)',
].join('; ')

export default async function globalSetup() {
  rmIfExists(TEST_SQLITE)

  // The dummy test env pins ActiveJob to the :test adapter (RSpec asserts on
  // enqueues), but e2e flows like CSV import only progress when jobs actually
  // run — execute them in-process for the e2e server only. Removed in
  // global-teardown; the DASHBOARD_E2E guard keeps a leftover file inert for
  // regular spec runs.
  writeFileSync(
    ASYNC_JOBS_INITIALIZER,
    [
      '# Written by packages/dashboard/e2e/global-setup.ts — safe to delete.',
      "ActiveJob::Base.queue_adapter = :async if ENV['DASHBOARD_E2E'] == '1'",
      '',
    ].join('\n'),
  )

  // One setting of each kind the connect form renders, so the integrations
  // spec can prove each saves and reads back. Registered after Spree's own
  // integrations list is set up, the way a provider gem registers its own.
  // `E2E Gateway` stands in for a payment provider gem: the gallery hides
  // test gateways such as Bogus, and the test app installs no real one.
  writeFileSync(
    TEST_INTEGRATION_INITIALIZER,
    [
      '# Written by packages/dashboard/e2e/global-setup.ts — safe to delete.',
      "if ENV['DASHBOARD_E2E'] == '1'",
      '  Rails.application.config.after_initialize do',
      '    unless defined?(::E2eRelay)',
      '      class ::E2eRelay < Spree::Integration',
      '        preference :account_id, :string',
      '        preference :api_secret, :password',
      '        preference :sync_interval, :integer, default: 15',
      '        preference :sandbox_mode, :boolean, default: true',
      '',
      "        def self.integration_name = 'E2E Relay'",
      '        def self.connection_preferences = %i[account_id api_secret]',
      '',
      "        # Refuses an account id starting with 'refused', so a spec can fail the check.",
      '        def can_connect?',
      "          return true unless preferred_account_id.to_s.start_with?('refused')",
      '',
      "          self.connection_error_message = 'E2E Relay refused this account'",
      '          false',
      '        end',
      '      end',
      '    end',
      "    Spree.integrations << 'E2eRelay' unless Spree.integrations.include?('E2eRelay')",
      '',
      '    unless defined?(::E2eGateway)',
      '      class ::E2eGateway < Spree::Gateway::Bogus',
      "        def self.display_name = 'E2E Gateway'",
      '',
      "        # What it needs for AI agents follows its key: 'agent-ready' has the profile,",
      "        # 'agent-declined' has it too but fails the test payment.",
      '        def agent_payment_requirements',
      "          ready = preferred_dummy_key.to_s.start_with?('agent-')",
      '          [',
      "            requirement('e2e_profile', ready ? 'met' : 'unmet', 'Create an E2E profile', 'https://gateway.example.com/profile'),",
      "            requirement('e2e_agents', 'unknown', 'Connect agents at E2E Gateway', 'https://gateway.example.com/agents'),",
      "            requirement('e2e_wallet', 'optional', 'Add an E2E wallet')",
      '          ]',
      '        end',
      '',
      '        def test_agent_payment',
      "          declined = preferred_dummy_key == 'agent-declined'",
      "          Spree::AgentPayments::TestPayment.new(status: declined ? 'failed' : 'succeeded', message: ('E2E card declined' if declined))",
      '        end',
      '',
      '        private',
      '',
      '        def requirement(code, status, message, url = nil)',
      '          Spree::AgentPayments::Requirement.new(code: code, status: status, message: message, url: url)',
      '        end',
      '      end',
      '    end',
      '    Spree.payment_methods << ::E2eGateway unless Spree.payment_methods.include?(::E2eGateway)',
      '  end',
      'end',
      '',
    ].join('\n'),
  )

  // Storefronts for the agentic shopping spec, which the test app cannot reach:
  // one ready for AI agents, one without a server-side key, one too old.
  writeFileSync(
    AGENT_STOREFRONTS_INITIALIZER,
    [
      '# Written by packages/dashboard/e2e/global-setup.ts — safe to delete.',
      "if ENV['DASHBOARD_E2E'] == '1'",
      '  Rails.application.config.after_initialize do',
      '    storefronts = Module.new do',
      '      def get(url, **options)',
      '        uri = URI.parse(url)',
      "        return super unless uri.host.to_s.end_with?('.agents.example.com')",
      '',
      "        kind = uri.host.split('.').first",
      "        if uri.path == '/mcp'",
      "          return Spree::GuardedFetch::Result.new(status: kind == 'old' ? 404 : 405, body: '')",
      '        end',
      "        return Spree::GuardedFetch::Result.new(status: 404, body: '') unless kind == 'ready'",
      '',
      '        service = { transport: \'mcp\', endpoint: "https://#{uri.host}/mcp" }',
      "        profile = { ucp: { services: { 'dev.ucp.shopping' => [service] } } }",
      '        Spree::GuardedFetch::Result.new(status: 200, body: profile.to_json)',
      '      end',
      '    end',
      '    Spree::GuardedFetch.singleton_class.prepend(storefronts)',
      '  end',
      'end',
      '',
    ].join('\n'),
  )

  writeFileSync(
    SLOT_PROBES_INITIALIZER,
    [
      '# Written by packages/dashboard/e2e/global-setup.ts — safe to delete.',
      "if ENV['DASHBOARD_E2E'] == '1'",
      '  Rails.application.config.after_initialize do',
      '    [Spree::Media, Spree::TaxRate, Spree::Variant].each do |model|',
      '      next if model.additional_permitted_attributes.include?({ metadata: {} })',
      '',
      '      model.additional_permitted_attributes += [{ metadata: {} }]',
      '    end',
      '  end',
      'end',
      '',
    ].join('\n'),
  )

  // The test environment caches nothing, so a repeated write would always run
  // again. Only the answers kept for an idempotency key are remembered: with
  // everything else cached, the login rate limit would stop the suite.
  writeFileSync(
    IDEMPOTENCY_CACHE_INITIALIZER,
    [
      '# Written by packages/dashboard/e2e/global-setup.ts — safe to delete.',
      "if ENV['DASHBOARD_E2E'] == '1'",
      '  Rails.cache = ActiveSupport::Cache::MemoryStore.new.extend(Module.new do',
      "    private def write_entry(key, ...) = key.start_with?('spree:idempotency:') ? super : true",
      '  end)',
      'end',
      '',
    ].join('\n'),
  )

  // The test environment logs every SQL statement and has the N+1 scanner
  // (Prosopite) fingerprint every query, which here only writes to a log that
  // nobody reads: together they took over a quarter of the server's time.
  // E2E_RAILS_LOG_LEVEL=debug brings the statements back; setting
  // SPREE_N_PLUS_ONE_GUARD keeps the scanner on.
  writeFileSync(
    QUIET_SERVER_INITIALIZER,
    [
      '# Written by packages/dashboard/e2e/global-setup.ts — safe to delete.',
      "if ENV['DASHBOARD_E2E'] == '1'",
      '  Rails.application.config.after_initialize do',
      "    Rails.logger.level = ENV.fetch('E2E_RAILS_LOG_LEVEL', 'info').to_sym",
      "    Prosopite.enabled = false if defined?(Prosopite) && !ENV.key?('SPREE_N_PLUS_ONE_GUARD')",
      '  end',
      'end',
      '',
    ].join('\n'),
  )

  const credentials = runRailsBootstrap(BOOTSTRAP_RUBY, RAILS_ENV)
  writeFileSync(CREDENTIALS_FILE, credentials)

  await startRails(PORT, RAILS_ENV, RAILS_PID_FILE)
}
