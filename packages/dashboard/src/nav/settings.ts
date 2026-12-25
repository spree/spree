import { Subject, settingsNav } from '@spree/dashboard-core'
import {
  BotIcon,
  Building2Icon,
  ClipboardCheckIcon,
  CreditCardIcon,
  GlobeIcon,
  GlobeLockIcon,
  InfoIcon,
  KeyRoundIcon,
  MailIcon,
  PackageIcon,
  PercentIcon,
  PlugIcon,
  RadioTowerIcon,
  ReturnRequestIcon,
  RssIcon,
  ScrollTextIcon,
  ShapesIcon,
  ShieldCheckIcon,
  ShoppingCartIcon,
  SparklesIcon,
  StoreIcon,
  TagIcon,
  TruckIcon,
  UploadIcon,
  UsersIcon,
  WarehouseIcon,
  WebhookIcon,
  WrenchIcon,
} from '@spree/dashboard-ui/icons'

// Built-in entries use `labelKey` so labels re-render on language change —
// see settings-sidebar.tsx for resolution. Plugins can still pass `label`
// directly when they don't bundle their own translation files.
//
// `descriptionKey` is what the settings landing page shows under each entry;
// `keywords` widen search so a merchant typing the word they know ("VAT",
// "SKU") reaches the page named something else.

settingsNav.addGroup({ key: 'store', labelKey: 'admin.settings_nav.groups.store', position: 100 })
settingsNav.addGroup({
  key: 'selling',
  labelKey: 'admin.settings_nav.groups.selling',
  position: 200,
})
settingsNav.addGroup({
  key: 'shipping',
  labelKey: 'admin.settings_nav.groups.shipping',
  position: 300,
})
settingsNav.addGroup({
  key: 'marketplace',
  labelKey: 'admin.settings_nav.groups.marketplace',
  position: 400,
})
settingsNav.addGroup({ key: 'team', labelKey: 'admin.settings_nav.groups.team', position: 500 })
settingsNav.addGroup({
  key: 'developer',
  labelKey: 'admin.settings_nav.groups.developer',
  position: 600,
})

// --- Store ------------------------------------------------------------------

settingsNav.add({
  key: 'settings.store',
  labelKey: 'admin.settings_nav.items.store',
  descriptionKey: 'admin.settings_nav.descriptions.store',
  keywords: ['general', 'name', 'seo', 'timezone', 'locale', 'units', 'weight', 'order numbers'],
  path: '/store',
  icon: StoreIcon,
  group: 'store',
  position: 100,
  subject: Subject.Store,
  // Every staff member can READ the store (shell data: name, logo, timezone,
  // currencies); only settings managers should see the page that edits it.
  action: 'update',
})

settingsNav.add({
  key: 'settings.storefront',
  labelKey: 'admin.settings_nav.items.storefront',
  descriptionKey: 'admin.settings_nav.descriptions.storefront',
  keywords: [
    'storefront url',
    'domain',
    'storefront access',
    'login required',
    'prices hidden',
    'guest checkout',
    'confirm step',
    'company',
    'phone',
    'address',
  ],
  path: '/storefront',
  icon: ShoppingCartIcon,
  group: 'store',
  position: 150,
  subject: Subject.Store,
  action: 'update',
})

settingsNav.add({
  key: 'settings.emails',
  labelKey: 'admin.settings_nav.items.emails',
  descriptionKey: 'admin.settings_nav.descriptions.emails',
  keywords: [
    'notifications',
    'transactional',
    'sender',
    'from address',
    'template',
    'liquid',
    'mjml',
    'order confirmation',
    'branding',
  ],
  path: '/emails',
  icon: MailIcon,
  group: 'store',
  position: 200,
  subject: Subject.Store,
  action: 'update',
})

settingsNav.add({
  key: 'settings.policies',
  labelKey: 'admin.settings_nav.items.policies',
  descriptionKey: 'admin.settings_nav.descriptions.policies',
  keywords: ['legal', 'terms', 'privacy', 'returns', 'refund', 'shipping policy'],
  path: '/policies',
  icon: ScrollTextIcon,
  group: 'store',
  position: 250,
  subject: Subject.Policy,
})

settingsNav.add({
  key: 'settings.ai-agents',
  labelKey: 'admin.settings_nav.items.ai_agents',
  descriptionKey: 'admin.settings_nav.descriptions.ai_agents',
  keywords: ['oauth', 'agents', 'mcp', 'claude', 'assistant', 'integrations', 'revoke'],
  path: '/ai-agents',
  icon: BotIcon,
  group: 'store',
  position: 260,
  subject: Subject.OauthApplication,
})

settingsNav.add({
  key: 'settings.channels',
  labelKey: 'admin.settings_nav.items.channels',
  descriptionKey: 'admin.settings_nav.descriptions.channels',
  keywords: ['storefront', 'sales channel', 'pos', 'marketplace'],
  path: '/channels',
  icon: RadioTowerIcon,
  group: 'store',
  position: 300,
  subject: Subject.Channel,
  // Every staff member reads channels for the shell, so `read` would show
  // the page to all of them; it is for whoever may change them.
  action: 'update',
})

settingsNav.add({
  key: 'settings.custom-field-definitions',
  labelKey: 'admin.settings_nav.items.custom_field_definitions',
  descriptionKey: 'admin.settings_nav.descriptions.custom_field_definitions',
  keywords: ['metafields', 'attributes', 'extra fields'],
  path: '/custom-field-definitions',
  icon: TagIcon,
  group: 'store',
  position: 400,
  subject: Subject.CustomFieldDefinition,
})

// --- Selling ----------------------------------------------------------------

settingsNav.add({
  key: 'settings.markets',
  labelKey: 'admin.settings_nav.items.markets',
  descriptionKey: 'admin.settings_nav.descriptions.markets',
  keywords: ['countries', 'regions', 'currency', 'international', 'cross-border'],
  path: '/markets',
  icon: GlobeIcon,
  group: 'selling',
  position: 100,
  subject: Subject.Market,
  // Every staff member reads markets for the shell, so `read` would show
  // the page to all of them; it is for whoever may change them.
  action: 'update',
})

settingsNav.add({
  key: 'settings.business-entities',
  labelKey: 'admin.settings_nav.items.business_entities',
  descriptionKey: 'admin.settings_nav.descriptions.business_entities',
  keywords: ['company', 'legal name', 'vat', 'tax number', 'invoice', 'invoice number'],
  path: '/business-entities',
  icon: Building2Icon,
  group: 'selling',
  position: 50,
  subject: Subject.BusinessEntity,
})

settingsNav.add({
  key: 'settings.payment-methods',
  labelKey: 'admin.settings_nav.items.payment_methods',
  descriptionKey: 'admin.settings_nav.descriptions.payment_methods',
  keywords: [
    'payment methods',
    'gateway',
    'provider',
    'stripe',
    'paypal',
    'checkout',
    'capture',
    'check',
  ],
  path: '/payment-methods',
  icon: CreditCardIcon,
  group: 'selling',
  position: 200,
  subject: Subject.PaymentMethod,
})

settingsNav.add({
  key: 'settings.agentic-shopping',
  labelKey: 'admin.settings_nav.items.agentic_shopping',
  descriptionKey: 'admin.settings_nav.descriptions.agentic_shopping',
  keywords: ['agents', 'ai', 'assistant', 'chatgpt', 'claude', 'mcp', 'ucp', 'stripe'],
  path: '/agentic-shopping',
  icon: SparklesIcon,
  group: 'selling',
  position: 250,
  // The page sets the storefront URL and which payment methods agents get.
  subjects: [Subject.Store, Subject.PaymentMethod],
  action: 'update',
})

settingsNav.add({
  key: 'settings.product-feeds',
  labelKey: 'admin.settings_nav.items.product_feeds',
  descriptionKey: 'admin.settings_nav.descriptions.product_feeds',
  keywords: ['google', 'merchant center', 'shopping', 'catalog', 'xml', 'feed'],
  path: '/product-feeds',
  icon: RssIcon,
  group: 'selling',
  position: 260,
  subject: Subject.DataFeed,
})

// Categories, rates and exemption reasons share one page, so a merchant
// setting up tax finds all of it in one place.
settingsNav.add({
  key: 'settings.taxes',
  labelKey: 'admin.settings_nav.items.taxes',
  descriptionKey: 'admin.settings_nav.descriptions.taxes',
  keywords: [
    'vat',
    'gst',
    'sales tax',
    'tax class',
    'tax categories',
    'tax rates',
    'rate',
    'percentage',
    'exemption',
    'exempt',
    'certificate',
    'avalara',
    'shipping address',
    'billing address',
  ],
  path: '/taxes',
  icon: PercentIcon,
  group: 'selling',
  position: 300,
  subjects: [Subject.TaxCategory, Subject.TaxRate, Subject.TaxExemptionReason],
})

settingsNav.add({
  key: 'settings.integrations',
  labelKey: 'admin.settings_nav.items.integrations',
  descriptionKey: 'admin.settings_nav.descriptions.integrations',
  keywords: ['apps', 'providers', 'credentials', 'easypost', 'avalara'],
  path: '/integrations',
  icon: PlugIcon,
  group: 'store',
  position: 500,
  subject: Subject.Integration,
})

// --- Shipping & delivery ----------------------------------------------------

settingsNav.add({
  key: 'settings.delivery-profiles',
  labelKey: 'admin.settings_nav.items.delivery_profiles',
  descriptionKey: 'admin.settings_nav.descriptions.delivery_profiles',
  keywords: ['shipping', 'rates', 'zones', 'carriers', 'delivery methods'],
  path: '/delivery-profiles',
  icon: TruckIcon,
  group: 'shipping',
  position: 100,
  subject: Subject.DeliveryProfile,
})

settingsNav.add({
  key: 'settings.stock-locations',
  labelKey: 'admin.settings_nav.items.stock_locations',
  descriptionKey: 'admin.settings_nav.descriptions.stock_locations',
  keywords: ['warehouse', 'inventory', 'fulfillment', 'pickup'],
  path: '/stock-locations',
  icon: WarehouseIcon,
  group: 'shipping',
  position: 200,
  subject: Subject.StockLocation,
})

settingsNav.add({
  key: 'settings.package-types',
  labelKey: 'admin.settings_nav.items.package_types',
  descriptionKey: 'admin.settings_nav.descriptions.package_types',
  keywords: ['box', 'carton', 'pallet', 'container', 'packaging', 'parcel', 'freight'],
  path: '/package-types',
  icon: PackageIcon,
  group: 'shipping',
  position: 250,
  subject: Subject.PackageType,
})

settingsNav.add({
  key: 'settings.product-types',
  labelKey: 'admin.settings_nav.items.product_types',
  descriptionKey: 'admin.settings_nav.descriptions.product_types',
  keywords: ['templates', 'prototypes', 'product template'],
  path: '/product-types',
  icon: ShapesIcon,
  group: 'shipping',
  position: 300,
  subject: Subject.ProductType,
})

// --- Returns & sellers ------------------------------------------------------

settingsNav.add({
  key: 'settings.reasons',
  labelKey: 'admin.settings_nav.items.reasons',
  descriptionKey: 'admin.settings_nav.descriptions.reasons',
  keywords: ['returns', 'refunds', 'claims', 'rma', 'reason'],
  path: '/reasons',
  icon: ReturnRequestIcon,
  group: 'shipping',
  position: 400,
  subject: Subject.ReturnReason,
})

// Named "Settings" in the sidebar because it already sits under a Marketplace
// header there; the breadcrumb has no such header, so it names the page in
// full.
settingsNav.add({
  key: 'settings.marketplace',
  labelKey: 'admin.settings_nav.items.marketplace',
  breadcrumbLabelKey: 'admin.settings_nav.breadcrumbs.marketplace',
  descriptionKey: 'admin.settings_nav.descriptions.marketplace',
  keywords: [
    'marketplace',
    'sellers',
    'approval',
    'review',
    'commission',
    'vat',
    'tax',
    'emails',
    'payouts',
    'payout provider',
    'schedule',
    'minimum payout',
  ],
  path: '/marketplace',
  icon: Building2Icon,
  group: 'marketplace',
  position: 100,
  // The form writes store preferences, so it needs the same permission as the
  // other store settings pages — not Seller, which reads as "manages sellers".
  subject: Subject.Store,
  action: 'update',
})

settingsNav.add({
  key: 'settings.seller-requirements',
  labelKey: 'admin.settings_nav.items.seller_requirements',
  descriptionKey: 'admin.settings_nav.descriptions.seller_requirements',
  keywords: ['marketplace', 'onboarding', 'approval', 'checklist'],
  path: '/seller-requirements',
  icon: ClipboardCheckIcon,
  group: 'marketplace',
  position: 200,
  subject: Subject.Seller,
})

// --- Users & permissions ----------------------------------------------------

settingsNav.add({
  key: 'settings.staff',
  labelKey: 'admin.settings_nav.items.staff',
  descriptionKey: 'admin.settings_nav.descriptions.staff',
  keywords: ['users', 'team', 'invite', 'admins'],
  path: '/staff',
  icon: UsersIcon,
  group: 'team',
  position: 100,
  subject: Subject.AdminUser,
})

settingsNav.add({
  key: 'settings.roles',
  labelKey: 'admin.settings_nav.items.roles',
  descriptionKey: 'admin.settings_nav.descriptions.roles',
  keywords: ['permissions', 'access', 'rbac'],
  path: '/roles',
  icon: ShieldCheckIcon,
  group: 'team',
  position: 200,
  subject: Subject.Role,
})

// --- Developer --------------------------------------------------------------

settingsNav.add({
  key: 'settings.api-keys',
  labelKey: 'admin.settings_nav.items.api_keys',
  descriptionKey: 'admin.settings_nav.descriptions.api_keys',
  keywords: ['tokens', 'secret key', 'publishable key', 'scopes'],
  path: '/api-keys',
  icon: KeyRoundIcon,
  group: 'developer',
  position: 100,
  subject: Subject.ApiKey,
})

settingsNav.add({
  key: 'settings.oauth_clients',
  labelKey: 'admin.settings_nav.items.oauth_clients',
  descriptionKey: 'admin.settings_nav.descriptions.oauth_clients',
  path: '/oauth-clients',
  icon: KeyRoundIcon,
  group: 'developer',
  position: 151,
  subject: Subject.OauthApplication,
})

settingsNav.add({
  key: 'settings.webhooks',
  labelKey: 'admin.settings_nav.items.webhooks',
  descriptionKey: 'admin.settings_nav.descriptions.webhooks',
  keywords: ['events', 'subscriptions', 'callbacks'],
  path: '/webhooks',
  icon: WebhookIcon,
  group: 'developer',
  position: 200,
  subject: Subject.WebhookEndpoint,
})

settingsNav.add({
  key: 'settings.allowed-origins',
  labelKey: 'admin.settings_nav.items.allowed_origins',
  descriptionKey: 'admin.settings_nav.descriptions.allowed_origins',
  keywords: ['cors', 'domains', 'headless'],
  path: '/allowed-origins',
  icon: GlobeLockIcon,
  group: 'developer',
  position: 300,
  subject: Subject.AllowedOrigin,
})

// The page spans import types and the API filters rows per type, but a
// merchant with no write permission anywhere can't run any import — gate the
// entry on products, the most common import subject.
settingsNav.add({
  key: 'settings.imports',
  labelKey: 'admin.settings_nav.items.imports',
  descriptionKey: 'admin.settings_nav.descriptions.imports',
  keywords: ['csv', 'upload', 'bulk', 'migration'],
  path: '/imports',
  icon: UploadIcon,
  group: 'developer',
  position: 400,
  subject: Subject.Product,
  action: 'update',
})

// Running a task can rewrite any data in the install, so the entry follows the
// same grant the API enforces rather than a proxy permission.
settingsNav.add({
  key: 'settings.maintenance-tasks',
  labelKey: 'admin.settings_nav.items.maintenance_tasks',
  descriptionKey: 'admin.settings_nav.descriptions.maintenance_tasks',
  keywords: ['backfill', 'reindex', 'upgrade', 'migration', 'data'],
  path: '/maintenance-tasks',
  icon: WrenchIcon,
  group: 'developer',
  position: 500,
  subject: Subject.MaintenanceTaskRun,
})

// The report reveals the running version and stack, so the entry follows the
// grant the API enforces.
settingsNav.add({
  key: 'settings.system-info',
  labelKey: 'admin.settings_nav.items.system_info',
  descriptionKey: 'admin.settings_nav.descriptions.system_info',
  keywords: ['diagnostics', 'version', 'bug', 'issue', 'report', 'support', 'debug'],
  path: '/system-info',
  icon: InfoIcon,
  group: 'developer',
  position: 600,
  subject: Subject.Store,
  action: 'manage',
})
