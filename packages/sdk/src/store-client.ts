import type {
  CodeInput,
  CountryCode,
  FileUploadCreateParams,
  ListParams,
  ListResponse,
  PaginatedResponse,
  UploadFileOptions,
} from '@spree/sdk-core'
import { getParams, transformListParams, uploadFile } from '@spree/sdk-core'
import type { RequestOptions, StoreRequestFn } from './request-options'
import type {
  AcceptCompanyInvitationParams,
  AcceptedCompanyInvitation,
  AddCompanyMemberParams,
  AddLineItemParams,
  Address,
  AddressCreateParams,
  AddressUpdateParams,
  AuthTokens,
  Cart,
  Category,
  CategoryListParams,
  Channel,
  Claim,
  ClaimFilters,
  ClaimSort,
  Collection,
  CollectionListParams,
  Company,
  CompanyAddressCreateParams,
  CompanyAddressUpdateParams,
  CompanyInvitation,
  CompanyInvitationFilters,
  CompanyInvitationSort,
  CompanyMembership,
  CompanyRole,
  CompletePaymentSessionParams,
  CompletePaymentSetupSessionParams,
  Country,
  CreateCartParams,
  CreateClaimParams,
  CreateDataRequestParams,
  CreateInvoiceRequestParams,
  CreateNewsletterSubscriberParams,
  CreateOrderDocumentParams,
  CreatePaymentParams,
  CreatePaymentSessionParams,
  CreatePaymentSetupSessionParams,
  CreateReturnParams,
  CreateTaxExemptionCertificateParams,
  CreateWishlistItemParams,
  CreateWishlistParams,
  CreditCard,
  Currency,
  Customer,
  CustomerRegistration,
  CustomFieldDefinition,
  CustomFieldDefinitionFilters,
  CustomFieldDefinitionSort,
  DataRequest,
  DeliveryMethod,
  DigitalLink,
  DigitalLinkFilters,
  DigitalLinkSort,
  FileUpload,
  GiftCard,
  Invoice,
  InvoiceRequest,
  Locale,
  LoginCredentials,
  LogoutParams,
  Market,
  NewsletterSubscriber,
  OauthAuthorizationParams,
  OauthConsentRequest,
  OauthGrant,
  OauthRedirect,
  Order,
  OrderDocument,
  OrderGroup,
  OrderListParams,
  Payment,
  PaymentMethod,
  PaymentSession,
  PaymentSetupSession,
  Policy,
  Product,
  ProductFiltersParams,
  ProductFiltersResponse,
  ProductListParams,
  ProductListResponse,
  ProductLookupParams,
  RefreshTokenParams,
  RegisterCompanyParams,
  RegisterParams,
  RequestEmailConfirmationParams,
  RequestNewsletterUnsubscribeParams,
  RequestPasswordResetParams,
  ResetPasswordParams,
  Return,
  ReturnFilters,
  ReturnSort,
  Seller,
  StockLocation,
  Store,
  StoreCredit,
  TaxExemptionCertificate,
  TaxExemptionReason,
  TaxIdentifier,
  TaxIdentifierKind,
  TaxIdentifierParams,
  UpdateCartParams,
  UpdateCompanyMemberParams,
  UpdateCompanyParams,
  UpdateCustomerParams,
  UpdateFulfillmentParams,
  UpdateLineItemParams,
  UpdatePaymentSessionParams,
  UpdateWishlistItemParams,
  UpdateWishlistParams,
  VerifyNewsletterSubscriberParams,
  Wishlist,
  WishlistItem,
} from './types'
import type {
  AddressFilters,
  AddressSort,
  CompanyFilters,
  CompanyMembershipFilters,
  CompanyMembershipSort,
  CompanyRoleFilters,
  CompanyRoleSort,
  CompanySort,
  CreditCardFilters,
  CreditCardSort,
  GiftCardFilters,
  GiftCardSort,
  InvoiceFilters,
  InvoiceSort,
  OrderDocumentFilters,
  OrderDocumentSort,
  OrderFilters,
  OrderSort,
  SellerFilters,
  SellerSort,
  StoreCreditFilters,
  StoreCreditSort,
  TaxExemptionCertificateFilters,
  TaxExemptionCertificateSort,
  WishlistFilters,
  WishlistSort,
} from './types/filters.generated'

// The category and collection go at the top level; only the filters are Ransack params.
function getFiltersParams(params: ProductFiltersParams = {}) {
  const { q, ...scope } = params
  return { ...scope, ...transformListParams({ q }) }
}

interface ApplyStoreCredit {
  /**
   * Apply store credit to the cart
   * @param cartId - Cart prefixed ID
   * @param amount - How much to apply, as a decimal string (`'10.00'`). Omit it to apply as much
   *   as the cart can use.
   */
  (cartId: string, amount?: string, options?: RequestOptions): Promise<Cart>
  /** @deprecated Pass the amount as a decimal string (`'25.00'`). A number is refused from 6.5. */
  (cartId: string, amount: number, options?: RequestOptions): Promise<Cart>
}

type CartReadParams = { expand?: string[]; fields?: string[] }

/** A page of a paginated list. */
type PageParams = { page?: number; limit?: number }

interface ListPolicies {
  /**
   * List store policies (return policy, privacy policy, terms of service, etc.)
   * @param params - The page to read and how many policies it holds
   */
  (params?: PageParams, options?: RequestOptions): Promise<PaginatedResponse<Policy>>
  /** @deprecated Pass request options as the second argument: `list({}, options)`. Removed in 6.5. */
  (options: RequestOptions): Promise<PaginatedResponse<Policy>>
}

// Every request option key; typed so that adding an option without listing it fails to compile.
const REQUEST_OPTION_KEYS: Record<keyof RequestOptions, true> = {
  token: true,
  spreeToken: true,
  locale: true,
  currency: true,
  country: true,
  channel: true,
  company: true,
  idempotencyKey: true,
  headers: true,
  signal: true,
  buyerIp: true,
  orderToken: true,
  bearerToken: true,
}

interface GetCart {
  /**
   * Get a cart by prefixed ID. Pass `expand: ['custom_fields']` for the
   * values the shopper filled in, which the cart leaves out otherwise.
   * @param cartId - Cart prefixed ID (e.g., "cart_abc123")
   * @param params - Associations to expand and fields to return
   */
  (cartId: string, params?: CartReadParams, options?: RequestOptions): Promise<Cart>
  /** @deprecated Pass request options third: `carts.get(id, {}, { spreeToken })`. Removed in 6.5. */
  (cartId: string, options?: RequestOptions): Promise<Cart>
}

// `pnpm docs:examples` writes the `@example` and `@see` tags on the methods
// below from examples/ and the API reference. Edit those, not the tags.
export class StoreClient {
  /**
   * Low-level request function for calling custom API endpoints.
   *
   * Uses the same auth headers, retry logic, and base URL as all built-in resources.
   * Paths are relative to `/api/v3/store`.
   *
   * @example
   * ```ts
   * const brands = await client.request<PaginatedResponse<Brand>>('GET', '/brands')
   * ```
   */
  readonly request: StoreRequestFn

  constructor(request: StoreRequestFn) {
    this.request = request
  }

  // ============================================
  // Authentication
  // ============================================

  readonly auth = {
    /**
     * Login with email and password
     *
     * @example
     * ```ts
     * const auth = await client.auth.login({
     *   email: 'customer@example.com',
     *   password: 'password123',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/authentication/login | API reference}
     */
    login: (credentials: LoginCredentials, options?: RequestOptions): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', '/auth/login', { ...options, body: credentials }),

    /**
     * Refresh access token using a refresh token.
     * Returns new access JWT + rotated refresh token.
     * No Authorization header needed — uses refresh_token in body.
     *
     * @example
     * ```ts
     * const auth = await client.auth.refresh({
     *   refresh_token: 'rt_xxx',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/authentication/refresh-token | API reference}
     */
    refresh: (params: RefreshTokenParams, options?: RequestOptions): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', '/auth/refresh', { ...options, body: params }),

    /**
     * Logout — revokes the refresh token.
     *
     * @example
     * ```ts
     * await client.auth.logout({
     *   refresh_token: 'rt_xxx',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/authentication/logout | API reference}
     */
    logout: (params: LogoutParams, options?: RequestOptions): Promise<void> =>
      this.request<void>('POST', '/auth/logout', { ...options, body: params }),
  }

  // ============================================
  // Products
  // ============================================

  readonly products = {
    /**
     * List products
     *
     * @example
     * ```ts
     * const products = await client.products.list({
     *   page: 1,
     *   limit: 25,
     *   sort: 'price',
     *   search: 'shirt',
     *   price_gte: '20',
     *   price_lte: '100',
     *   with_option_value_ids: ['optval_abc', 'optval_def'],
     *   expand: ['variants', 'media'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/list-products | API reference}
     */
    list: (
      params?: ProductListParams & ProductLookupParams,
      options?: RequestOptions,
    ): Promise<ProductListResponse> => {
      const { ids, ...rest } = params ?? {}
      return this.request<ProductListResponse>('GET', '/products', {
        ...options,
        params: { ...transformListParams(rest), ...(ids && { 'ids[]': ids }) },
      })
    },

    /**
     * Get a product by ID or slug
     *
     * @example
     * ```ts
     * const product = await client.products.get('spree-tote', {
     *   expand: ['variants', 'media'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/get-a-product | API reference}
     */
    get: (
      idOrSlug: string,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<Product> =>
      this.request<Product>('GET', `/products/${idOrSlug}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * Get available filters for products
     * Returns filter options (price range, availability, option types, categories) with counts
     *
     * @example
     * ```ts
     * const filters = await client.products.filters({
     *   category_id: 'ctg_abc123',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/get-product-filters | API reference}
     */
    filters: (
      params?: ProductFiltersParams,
      options?: RequestOptions,
    ): Promise<ProductFiltersResponse> =>
      this.request<ProductFiltersResponse>('GET', '/products/filters', {
        ...options,
        params: getFiltersParams(params),
      }),
  }

  // ============================================
  // Categories
  // ============================================

  readonly categories = {
    /**
     * List categories
     *
     * @example
     * ```ts
     * const categories = await client.categories.list({
     *   page: 1,
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/list-categories | API reference}
     */
    list: (
      params?: CategoryListParams,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Category>> =>
      this.request<PaginatedResponse<Category>>('GET', '/categories', {
        ...options,
        params: transformListParams({ ...params }),
      }),

    /**
     * Get a category by ID or permalink
     *
     * @example
     * ```ts
     * const category = await client.categories.get('categories/clothing/shirts', {
     *   expand: ['children'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/get-a-category | API reference}
     */
    get: (
      idOrPermalink: string,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<Category> =>
      this.request<Category>('GET', `/categories/${idOrPermalink}`, {
        ...options,
        params: getParams(params),
      }),
  }

  /**
   * Collections — flat, merchandising-driven product groupings ("Summer Sale",
   * "New Arrivals"). Membership may be curated by the merchant or maintained
   * automatically from rules; either way it reads the same from the storefront.
   */
  /**
   * Public seller profiles on a marketplace. Only sellers a shopper can
   * currently buy from are listed — see the Store Sellers endpoint.
   */
  readonly sellers = {
    /**
     * List sellers. Paginated like every other collection (`page`, `limit`),
     * and filterable through Ransack — `q[name_cont]` for a name search,
     * `sort` for ordering.
     *
     * Only sellers a shopper can currently buy from are returned; one still
     * onboarding, suspended, or away on holiday is omitted.
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/sellers/list-sellers | API reference}
     */
    list: (
      params?: ListParams<SellerFilters, SellerSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Seller>> =>
      this.request<PaginatedResponse<Seller>>('GET', '/sellers', {
        ...options,
        params: transformListParams({ ...params }),
      }),

    /**
     * By slug or prefixed ID, so a storefront can route `/sellers/sparks-audio`.
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/sellers/get-a-seller | API reference}
     */
    get: (
      idOrSlug: string,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<Seller> =>
      this.request<Seller>('GET', `/sellers/${idOrSlug}`, {
        ...options,
        params: getParams(params),
      }),
  }

  readonly collections = {
    /**
     * List collections
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/list-collections | API reference}
     */
    list: (
      params?: CollectionListParams,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Collection>> =>
      this.request<PaginatedResponse<Collection>>('GET', '/collections', {
        ...options,
        params: transformListParams({ ...params }),
      }),

    /**
     * Get a collection by ID or permalink
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/get-a-collection | API reference}
     */
    get: (
      idOrPermalink: string,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<Collection> =>
      this.request<Collection>('GET', `/collections/${idOrPermalink}`, {
        ...options,
        params: getParams(params),
      }),

    products: {
      /**
       * List the products in a collection — the collection's product listing
       * page. Accepts the same filters and sorts as `products.list`; when
       * `sort` is omitted the collection's own `sort_order` applies, so a
       * merchant's chosen ordering (including their manual arrangement) is
       * what a shopper sees by default.
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/product-catalog/list-collection-products | API reference}
       */
      list: (
        idOrPermalink: string,
        params?: ProductListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Product>> =>
        this.request<PaginatedResponse<Product>>('GET', `/collections/${idOrPermalink}/products`, {
          ...options,
          params: transformListParams({ ...params }),
        }),
    },
  }

  // ============================================
  // Countries, Currencies & Locales
  // ============================================

  readonly countries = {
    /**
     * List countries available in the store
     * Each country includes currency and default_locale derived from its market
     *
     * @example
     * ```ts
     * const countries = await client.countries.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/list-countries | API reference}
     */
    list: (options?: RequestOptions): Promise<ListResponse<Country>> =>
      this.request<ListResponse<Country>>('GET', '/countries', options),

    /**
     * Get a country by ISO code
     * Use `?expand=states` to expand states for address forms
     * @param iso - ISO 3166-1 alpha-2 code (e.g., "US", "DE")
     * @example
     * ```ts
     * const country = await client.countries.get('US')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/get-a-country | API reference}
     */
    get: (
      iso: CodeInput<CountryCode>,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<Country> =>
      this.request<Country>('GET', `/countries/${iso}`, {
        ...options,
        params: getParams(params),
      }),
  }

  readonly agentPaymentMethods = {
    /**
     * List the payment methods shoppers' AI agents can pay with, each with the
     * handlers it offers in `agent_payment_handlers`. Needs no cart.
     *
     * @example
     * ```ts
     * const { data: paymentMethods } = await client.agentPaymentMethods.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/list-payment-methods-for-ai-agents | API reference}
     */
    list: (options?: RequestOptions): Promise<ListResponse<PaymentMethod>> =>
      this.request<ListResponse<PaymentMethod>>('GET', '/agent_payment_methods', options),
  }

  readonly currencies = {
    /**
     * List currencies supported by the store (derived from markets)
     *
     * @example
     * ```ts
     * const currencies = await client.currencies.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/list-supported-currencies | API reference}
     */
    list: (options?: RequestOptions): Promise<ListResponse<Currency>> =>
      this.request<ListResponse<Currency>>('GET', '/currencies', options),
  }

  readonly taxIdentifierKinds = {
    /**
     * Lists the kinds of tax number a form can offer, with their names.
     *
     * @example
     * ```ts
     * // The kinds a form can offer, named in the language of the request.
     * const { data: kinds } = await client.taxIdentifierKinds.list({ locale: 'de' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/store/list-tax-number-kinds | API reference}
     */
    list: (options?: RequestOptions): Promise<ListResponse<TaxIdentifierKind>> =>
      this.request<ListResponse<TaxIdentifierKind>>('GET', '/tax_identifier_kinds', options),
  }

  /** Why a company buys without tax, for the certificate form. */
  readonly taxExemptionReasons = {
    /**
     * Lists the reasons the store takes on an exemption certificate. For
     * signed-in customers.
     *
     * @example
     * ```ts
     * const { data: reasons } = await client.taxExemptionReasons.list({ token: '<token>' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-tax-exemption-reasons | API reference}
     */
    list: (options?: RequestOptions): Promise<ListResponse<TaxExemptionReason>> =>
      this.request<ListResponse<TaxExemptionReason>>('GET', '/tax_exemption_reasons', options),
  }

  readonly locales = {
    /**
     * List locales supported by the store (derived from markets)
     *
     * @example
     * ```ts
     * const locales = await client.locales.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/list-supported-locales | API reference}
     */
    list: (options?: RequestOptions): Promise<ListResponse<Locale>> =>
      this.request<ListResponse<Locale>>('GET', '/locales', options),
  }

  readonly channel = {
    /**
     * Get the channel this client's requests resolve to (API-key binding →
     * `channel` client option → store default), including the resolved
     * `storefront_access` posture (`public` | `prices_hidden` |
     * `login_required`) and whether guest checkout is allowed. Reachable
     * before authentication so gated storefronts can render a sign-in wall.
     *
     * @example
     * ```ts
     * const channel = await client.channel.get()
     *
     * if (channel.storefront_access === 'login_required') {
     *   // render a sign-in wall before any catalog UI
     * }
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/channel/get-the-current-channel | API reference}
     */
    get: (options?: RequestOptions): Promise<Channel> =>
      this.request<Channel>('GET', '/channel', options),
  }

  readonly store = {
    /**
     * Get the current store's name and default SEO metadata (`seo_title`,
     * `meta_description`) in the request locale. A field without a
     * translation falls back to the store's default locale. It also says
     * whether customers can register a company (`company_registration`) and
     * whether to show sellers (`seller_pages`).
     *
     * @example
     * ```ts
     * const store = await client.store.get()
     *
     * const title = store.seo_title ?? store.name
     * const description = store.meta_description
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/store/get-the-current-store | API reference}
     */
    get: (options?: RequestOptions): Promise<Store> =>
      this.request<Store>('GET', '/store', options),
  }

  // ============================================
  // Policies
  // ============================================

  readonly deliveryMethods = {
    /**
     * List storefront-visible delivery methods.
     * Filter by fulfillment_type to discover pickup options.
     *
     * @example
     * ```ts
     * const { data: pickupMethods } = await client.deliveryMethods.list({
     *   fulfillment_type: 'pickup',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/delivery/list-delivery-methods | API reference}
     */
    list: (
      params?: {
        fulfillment_type?: 'shipping' | 'digital' | 'pickup' | 'pickup_point'
      } & PageParams,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DeliveryMethod>> =>
      this.request<PaginatedResponse<DeliveryMethod>>('GET', '/delivery_methods', {
        ...options,
        params: params,
      }),

    get: (id: string, options?: RequestOptions): Promise<DeliveryMethod> =>
      this.request<DeliveryMethod>('GET', `/delivery_methods/${id}`, options),

    /**
     * Pickup-enabled stock locations for a pickup delivery method.
     * Pass cart_id to keep only locations able to fulfill the whole cart
     * from local stock.
     *
     * @example
     * ```ts
     * const { data: pickupLocations } = await client.deliveryMethods.pickupLocations('dm_abc123', {
     *   cart_id: 'cart_abc123',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/delivery/list-pickup-locations | API reference}
     */
    pickupLocations: (
      id: string,
      params?: { cart_id?: string },
      options?: RequestOptions,
    ): Promise<{ data: StockLocation[] }> =>
      this.request<{ data: StockLocation[] }>('GET', `/delivery_methods/${id}/pickup_locations`, {
        ...options,
        params: params,
      }),

    /** Third-party pickup points near the customer (pickup_point methods). */
    pickupPoints: (
      id: string,
      params: { latitude: number; longitude: number },
      options?: RequestOptions,
    ): Promise<{ data: Array<Record<string, unknown>> }> =>
      this.request<{ data: Array<Record<string, unknown>> }>(
        'GET',
        `/delivery_methods/${id}/pickup_points`,
        {
          ...options,
          params: params,
        },
      ),
  }

  readonly policies = {
    /**
     * List store policies (return policy, privacy policy, terms of service, etc.)
     *
     * @example
     * ```ts
     * const policies = await client.policies.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/policies/list-store-policies | API reference}
     */
    list: ((params?: PageParams | RequestOptions, options?: RequestOptions) => {
      // The one-argument call with request options, from before `params`.
      if (
        !options &&
        params &&
        Object.keys(params).some((key) => Object.hasOwn(REQUEST_OPTION_KEYS, key))
      ) {
        return this.request<PaginatedResponse<Policy>>('GET', '/policies', params as RequestOptions)
      }
      return this.request<PaginatedResponse<Policy>>('GET', '/policies', {
        ...options,
        params: params as PageParams | undefined,
      })
    }) as ListPolicies,

    /**
     * Get a policy by slug or prefixed ID
     * @param id - Policy slug (e.g., 'return-policy') or prefixed ID (e.g., 'pol_abc123')
     * @example
     * ```ts
     * const policy = await client.policies.get('return-policy')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/policies/get-a-policy | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Policy> =>
      this.request<Policy>('GET', `/policies/${id}`, options),
  }

  // ============================================
  // Custom fields
  // ============================================

  readonly customFieldDefinitions = {
    /**
     * List the custom fields shoppers fill in, with each field's type, label
     * and rules. Filter with `resource_type_eq: 'order'` for the fields asked
     * at checkout, or `'customer'` for registration and the account, then
     * write values by `full_key` in `custom_fields` on the cart or customer.
     *
     * @example
     * ```ts
     * // The fields to ask for at checkout, with their type, label and rules.
     * // They are order fields: the cart holds them until checkout completes, then
     * // they move to the order. There is no separate `cart` type to ask for.
     * const checkoutFields = await client.customFieldDefinitions.list({
     *   resource_type_eq: 'order',
     * })
     *
     * // The fields to ask for at registration and in the customer's account.
     * const accountFields = await client.customFieldDefinitions.list({
     *   resource_type_eq: 'customer',
     * })
     *
     * // The fields to ask for when a customer registers a company.
     * const companyFields = await client.customFieldDefinitions.list({
     *   resource_type_eq: 'company',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/custom-fields/list-the-custom-fields-shoppers-fill-in | API reference}
     */
    list: (
      params?: ListParams<CustomFieldDefinitionFilters, CustomFieldDefinitionSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<CustomFieldDefinition>> =>
      this.request<PaginatedResponse<CustomFieldDefinition>>('GET', '/custom_field_definitions', {
        ...options,
        params: transformListParams({ ...params }),
      }),
  }

  // ============================================
  // Markets
  // ============================================

  readonly markets = {
    /**
     * List all markets for the current store
     *
     * @example
     * ```ts
     * const markets = await client.markets.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/list-markets | API reference}
     */
    list: (options?: RequestOptions): Promise<ListResponse<Market>> =>
      this.request<ListResponse<Market>>('GET', '/markets', options),

    /**
     * Get a market by prefixed ID
     * @param id - Market prefixed ID (e.g., "mkt_k5nR8xLq")
     * @example
     * ```ts
     * const market = await client.markets.get('mkt_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/get-a-market | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Market> =>
      this.request<Market>('GET', `/markets/${id}`, options),

    /**
     * Resolve which market applies for a given country
     * @param country - ISO 3166-1 alpha-2 code (e.g., "DE", "US")
     * @example
     * ```ts
     * const market = await client.markets.resolve('DE')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/resolve-market-by-country | API reference}
     */
    resolve: (country: CodeInput<CountryCode>, options?: RequestOptions): Promise<Market> =>
      this.request<Market>('GET', '/markets/resolve', {
        ...options,
        params: { country },
      }),

    /**
     * Nested resource: Countries in a market
     */
    countries: {
      /**
       * List countries belonging to a market
       * @param marketId - Market prefixed ID
       * @example
       * ```ts
       * const countries = await client.markets.countries.list('mkt_xxx')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/list-countries-in-a-market | API reference}
       */
      list: (marketId: string, options?: RequestOptions): Promise<ListResponse<Country>> =>
        this.request<ListResponse<Country>>('GET', `/markets/${marketId}/countries`, options),

      /**
       * Get a country by ISO code within a market
       * @param marketId - Market prefixed ID
       * @param iso - Country ISO code (e.g., "DE")
       * @example
       * ```ts
       * const country = await client.markets.countries.get('mkt_xxx', 'DE')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/markets/get-a-country-in-a-market | API reference}
       */
      get: (
        marketId: string,
        iso: CodeInput<CountryCode>,
        params?: { expand?: string[]; fields?: string[] },
        options?: RequestOptions,
      ): Promise<Country> =>
        this.request<Country>('GET', `/markets/${marketId}/countries/${iso}`, {
          ...options,
          params: getParams(params),
        }),
    },
  }

  // ============================================
  // Carts
  // ============================================

  readonly carts = {
    /**
     * List all active (incomplete) carts for the authenticated user
     *
     * @example
     * ```ts
     * const carts = await client.carts.list({
     *   token: '<token>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/list-active-carts | API reference}
     */
    list: (options?: RequestOptions): Promise<PaginatedResponse<Cart>> =>
      this.request<PaginatedResponse<Cart>>('GET', '/carts', options),

    /**
     * @example
     * ```ts
     * const cart = await client.carts.get(
     *   'cart_abc123',
     *   { expand: ['custom_fields'] },
     *   { spreeToken: '<cart-token>' },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/get-a-cart | API reference}
     */
    get: ((cartId: string, params?: CartReadParams | RequestOptions, options?: RequestOptions) => {
      // Deprecated two-argument call: request options second, no params.
      if (
        !options &&
        params &&
        Object.keys(params).some((key) => Object.hasOwn(REQUEST_OPTION_KEYS, key))
      ) {
        return this.request<Cart>('GET', `/carts/${cartId}`, params as RequestOptions)
      }
      return this.request<Cart>('GET', `/carts/${cartId}`, {
        ...options,
        params: getParams(params as CartReadParams),
      })
    }) as GetCart,

    /**
     * Create a new cart
     * @param params - Optional cart parameters (e.g., metadata, items)
     * @example
     * ```ts
     * // Create an empty cart
     * const cart = await client.carts.create()
     *
     * // Create a cart with items
     * const cartWithItems = await client.carts.create({
     *   items: [{ variant_id: 'variant_abc123', quantity: 2 }],
     * })
     *
     * // Create a cart with custom fields the shopper filled in. Each key is the
     * // `full_key` of a definition from `client.customFieldDefinitions.list()`.
     * const cartWithCustomFields = await client.carts.create({
     *   items: [{ variant_id: 'variant_abc123', quantity: 1 }],
     *   custom_fields: [
     *     { key: 'checkout.delivery_date', value: '2026-12-18' },
     *     { key: 'checkout.gift_message', value: 'Happy birthday, Anna!' },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/create-a-new-cart | API reference}
     */
    create: (params?: CreateCartParams, options?: RequestOptions): Promise<Cart> =>
      this.request<Cart>('POST', '/carts', {
        ...options,
        body: params,
      }),

    /**
     * Update a cart (email, addresses, special instructions)
     * @param cartId - Cart prefixed ID
     * @param params - Cart update parameters
     * @example
     * ```ts
     * const cart = await client.carts.update(
     *   'cart_abc123',
     *   {
     *     email: 'customer@example.com',
     *     shipping_address: {
     *       first_name: 'John',
     *       last_name: 'Doe',
     *       address1: '123 Main St',
     *       city: 'New York',
     *       postal_code: '10001',
     *       country_code: 'US',
     *       state_abbr: 'NY',
     *     },
     *     // What the shopper filled in at checkout. A blank value removes a field,
     *     // and fields not named here are left as they are.
     *     custom_fields: [{ key: 'checkout.delivery_date', value: '2026-12-18' }],
     *   },
     *   {
     *     spreeToken: '<cart-token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/update-a-cart | API reference}
     */
    update: (cartId: string, params: UpdateCartParams, options?: RequestOptions): Promise<Cart> =>
      this.request<Cart>('PATCH', `/carts/${cartId}`, {
        ...options,
        body: params,
      }),

    /**
     * Delete/abandon a cart
     * @param cartId - Cart prefixed ID
     * @example
     * ```ts
     * await client.carts.delete('cart_abc123', {
     *   spreeToken: '<cart-token>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/delete-a-cart | API reference}
     */
    delete: (cartId: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/carts/${cartId}`, options),

    /**
     * Associate a guest cart with the currently authenticated user
     * @param cartId - Cart prefixed ID
     * @param options - Must include `token` (JWT) for authentication
     * @example
     * ```ts
     * const cart = await client.carts.associate('cart_abc123', {
     *   token: '<token>',
     *   spreeToken: '<cart-token>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/associate-guest-cart-with-authenticated-user | API reference}
     */
    associate: (cartId: string, options: RequestOptions): Promise<Cart> =>
      this.request<Cart>('PATCH', `/carts/${cartId}/associate`, options),

    /**
     * Replace a guest cart's token, so whoever built the cart (a shopping
     * agent, or anyone who sent its checkout link) loses access to it.
     * Returns the cart carrying the new token; store it in place of the old one.
     *
     * Pass `idempotencyKey` to make the call safe to retry. If the answer is
     * lost, calling again with the same key, publishable key and old token
     * returns the same new token for 24 hours. Without a key, the old token is
     * refused once it has been replaced, and the cart cannot be recovered.
     * @param cartId - Cart prefixed ID
     * @param options - Must include `spreeToken` (the current cart token); pass
     *   `idempotencyKey` so a retry gets the same new token
     * @example
     * ```ts
     * const cart = await client.carts.rotateToken('cart_abc123', {
     *   spreeToken: '<cart-token>',
     *   // Reuse this key when retrying: the retry gets the same new token
     *   idempotencyKey: '<idempotency-key>',
     * })
     *
     * // cart.token is the new token; the old one no longer opens the cart
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/replace-the-cart-token | API reference}
     */
    rotateToken: (cartId: string, options: RequestOptions): Promise<Cart> =>
      this.request<Cart>('PATCH', `/carts/${cartId}/token`, options),

    /**
     * Complete the cart and finalize the purchase.
     * Returns an Order (not Cart). In a marketplace, a cart holding several
     * sellers' goods divides into one order per seller, and the group it
     * produced is what comes back — narrow the result with `isOrderGroup`.
     * @param cartId - Cart prefixed ID
     * @example
     * ```ts
     * const order = await client.carts.complete('cart_abc123', {
     *   spreeToken: '<cart-token>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/complete-cart | API reference}
     */
    complete: (cartId: string, options?: RequestOptions): Promise<Order | OrderGroup> =>
      this.request<Order | OrderGroup>('POST', `/carts/${cartId}/complete`, options),

    /**
     * Nested resource: the addresses this cart may be shipped or billed to —
     * the buyer's own book, plus the book of the company set as the cart's
     * `company_id` and the sites that company inherits from the ones above
     * it, limited to the countries the cart's market sells to. Every address
     * listed here is accepted as `shipping_address_id` or `billing_address_id`
     * on the cart.
     *
     * Requires a customer JWT (`token`), unlike the rest of the cart calls: it
     * returns the account's address books rather than the cart's own data, so a
     * guest cart token is not accepted. A guest cart has neither book anyway.
     */
    addresses: {
      /**
       * List the addresses this cart may use. Requires a customer JWT.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const addresses = await client.carts.addresses.list(
       *   'cart_abc123',
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/list-addresses-this-cart-may-use | API reference}
       */
      list: (
        cartId: string,
        params?: ListParams<AddressFilters, AddressSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Address>> =>
        this.request<PaginatedResponse<Address>>('GET', `/carts/${cartId}/addresses`, {
          ...options,
          params: transformListParams({ ...params }),
        }),
    },

    /**
     * Nested resource: Line items
     */
    items: {
      /**
       * Add an item to the cart.
       * Returns the updated cart with recalculated totals.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const cart = await client.carts.items.create(
       *   'cart_abc123',
       *   {
       *     variant_id: 'variant_abc123',
       *     quantity: 2,
       *     // What the shopper typed for this product, from its `line_item_fields`.
       *     // Two adds with different values become two lines.
       *     custom_fields: [{ key: 'custom.engraving', value: 'Anna' }],
       *   },
       *   {
       *     spreeToken: '<cart-token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/add-item-to-cart | API reference}
       */
      create: (
        cartId: string,
        params: AddLineItemParams,
        options?: RequestOptions,
      ): Promise<Cart> =>
        this.request<Cart>('POST', `/carts/${cartId}/items`, {
          ...options,
          body: params,
        }),

      /**
       * Update a line item quantity.
       * Returns the updated cart with recalculated totals.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const cart = await client.carts.items.update(
       *   'cart_abc123',
       *   'li_abc123',
       *   {
       *     quantity: 5,
       *     // Changes the values on this line; fields not named keep theirs.
       *     custom_fields: [{ key: 'custom.engraving', value: 'Ben' }],
       *   },
       *   {
       *     spreeToken: '<cart-token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/update-line-item-quantity | API reference}
       */
      update: (
        cartId: string,
        lineItemId: string,
        params: UpdateLineItemParams,
        options?: RequestOptions,
      ): Promise<Cart> =>
        this.request<Cart>('PATCH', `/carts/${cartId}/items/${lineItemId}`, {
          ...options,
          body: params,
        }),

      /**
       * Remove a line item from the cart.
       * Returns the updated cart with recalculated totals.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const cart = await client.carts.items.delete('cart_abc123', 'li_abc123', {
       *   spreeToken: '<cart-token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/remove-line-item-from-cart | API reference}
       */
      delete: (cartId: string, lineItemId: string, options?: RequestOptions): Promise<Cart> =>
        this.request<Cart>('DELETE', `/carts/${cartId}/items/${lineItemId}`, options),
    },

    /**
     * Nested resource: Discount codes
     */
    discountCodes: {
      /**
       * Apply a discount code to the cart
       * @param cartId - Cart prefixed ID
       * @param code - Promotion discount code to apply (e.g., 'SAVE10')
       * @example
       * ```ts
       * const cart = await client.carts.discountCodes.apply('cart_abc123', 'SAVE10', {
       *   spreeToken: '<cart-token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/apply-discount-code | API reference}
       */
      apply: (cartId: string, code: string, options?: RequestOptions): Promise<Cart> =>
        this.request<Cart>('POST', `/carts/${cartId}/discount_codes`, {
          ...options,
          body: { code },
        }),

      /**
       * Remove a discount code from the cart
       * @param cartId - Cart prefixed ID
       * @param code - The discount code string to remove (e.g., 'SAVE10')
       * @example
       * ```ts
       * const cart = await client.carts.discountCodes.remove('cart_abc123', 'SAVE10', {
       *   spreeToken: '<cart-token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/remove-discount-code | API reference}
       */
      remove: (cartId: string, code: string, options?: RequestOptions): Promise<Cart> =>
        this.request<Cart>('DELETE', `/carts/${cartId}/discount_codes/${code}`, options),
    },

    /**
     * Nested resource: Gift cards
     */
    giftCards: {
      /**
       * Apply a gift card to the cart.
       * Gift cards are treated as a payment method — the cart total remains unchanged
       * while `amount_due` is reduced.
       * @param cartId - Cart prefixed ID
       * @param code - Gift card code to apply
       * @example
       * ```ts
       * const cart = await client.carts.giftCards.apply('cart_abc123', 'GC-ABCD-1234', {
       *   spreeToken: '<cart-token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/apply-gift-card | API reference}
       */
      apply: (cartId: string, code: string, options?: RequestOptions): Promise<Cart> =>
        this.request<Cart>('POST', `/carts/${cartId}/gift_cards`, {
          ...options,
          body: { code },
        }),

      /**
       * Remove the applied gift card from the cart
       * @param cartId - Cart prefixed ID
       * @param giftCardId - Gift card prefixed ID (e.g., 'gc_abc123')
       * @example
       * ```ts
       * const cart = await client.carts.giftCards.remove('cart_abc123', 'gc_abc123', {
       *   spreeToken: '<cart-token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/remove-gift-card | API reference}
       */
      remove: (cartId: string, giftCardId: string, options?: RequestOptions): Promise<Cart> =>
        this.request<Cart>('DELETE', `/carts/${cartId}/gift_cards/${giftCardId}`, options),
    },

    /**
     * Nested resource: Fulfillments
     */
    fulfillments: {
      /**
       * Select a delivery rate for a specific fulfillment.
       * Returns the updated cart with recalculated totals.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const cart = await client.carts.fulfillments.update(
       *   'cart_abc123',
       *   'ful_abc123',
       *   {
       *     selected_delivery_rate_id: 'dr_abc123',
       *   },
       *   {
       *     spreeToken: '<cart-token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/select-delivery-rate-for-fulfillment | API reference}
       */
      update: (
        cartId: string,
        fulfillmentId: string,
        params: UpdateFulfillmentParams,
        options?: RequestOptions,
      ): Promise<Cart> =>
        this.request<Cart>('PATCH', `/carts/${cartId}/fulfillments/${fulfillmentId}`, {
          ...options,
          body: params,
        }),
    },

    /**
     * Nested resource: Payments
     */
    payments: {
      /**
       * Create a payment for a non-session payment method (e.g. Check, Cash on Delivery, Bank Transfer).
       * For session-based payment methods (e.g. Stripe, PayPal), use carts.paymentSessions.create() instead.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const payment = await client.carts.payments.create(
       *   'cart_abc123',
       *   {
       *     payment_method_id: 'pm_abc123',
       *   },
       *   {
       *     spreeToken: '<cart-token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/create-payment | API reference}
       */
      create: (
        cartId: string,
        params: CreatePaymentParams,
        options?: RequestOptions,
      ): Promise<Payment> =>
        this.request<Payment>('POST', `/carts/${cartId}/payments`, { ...options, body: params }),
    },

    /**
     * Nested resource: Payment sessions
     */
    paymentSessions: {
      /**
       * Create a payment session for the cart.
       * Delegates to the payment gateway to initialize a provider-specific session.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const session = await client.carts.paymentSessions.create(
       *   'cart_abc123',
       *   {
       *     payment_method_id: 'pm_abc123',
       *   },
       *   {
       *     spreeToken: '<cart-token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/create-payment-session | API reference}
       */
      create: (
        cartId: string,
        params: CreatePaymentSessionParams,
        options?: RequestOptions,
      ): Promise<PaymentSession> =>
        this.request<PaymentSession>('POST', `/carts/${cartId}/payment_sessions`, {
          ...options,
          body: params,
        }),

      /**
       * Get a payment session by ID
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const session = await client.carts.paymentSessions.get('cart_abc123', 'ps_abc123', {
       *   spreeToken: '<cart-token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/get-payment-session | API reference}
       */
      get: (cartId: string, sessionId: string, options?: RequestOptions): Promise<PaymentSession> =>
        this.request<PaymentSession>(
          'GET',
          `/carts/${cartId}/payment_sessions/${sessionId}`,
          options,
        ),

      /**
       * Update a payment session.
       * Delegates to the payment gateway to sync changes with the provider.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const session = await client.carts.paymentSessions.update(
       *   'cart_abc123',
       *   'ps_abc123',
       *   {
       *     amount: '50.00',
       *   },
       *   {
       *     spreeToken: '<cart-token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/update-payment-session | API reference}
       */
      update: (
        cartId: string,
        sessionId: string,
        params: UpdatePaymentSessionParams,
        options?: RequestOptions,
      ): Promise<PaymentSession> =>
        this.request<PaymentSession>('PATCH', `/carts/${cartId}/payment_sessions/${sessionId}`, {
          ...options,
          body: params,
        }),

      /**
       * Complete a payment session.
       * Confirms the payment with the provider, triggering capture/authorization.
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const session = await client.carts.paymentSessions.complete(
       *   'cart_abc123',
       *   'ps_abc123',
       *   {
       *     session_result: 'success',
       *   },
       *   {
       *     spreeToken: '<cart-token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/complete-payment-session | API reference}
       */
      complete: (
        cartId: string,
        sessionId: string,
        params?: CompletePaymentSessionParams,
        options?: RequestOptions,
      ): Promise<PaymentSession> =>
        this.request<PaymentSession>(
          'PATCH',
          `/carts/${cartId}/payment_sessions/${sessionId}/complete`,
          { ...options, body: params },
        ),
    },

    /**
     * Store credits
     */
    storeCredits: {
      /**
       * @example
       * ```ts
       * const cart = await client.carts.storeCredits.apply('cart_abc123', '10.00', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/apply-store-credit | API reference}
       */
      apply: ((cartId: string, amount?: string | number, options?: RequestOptions): Promise<Cart> =>
        this.request<Cart>('POST', `/carts/${cartId}/store_credits`, {
          ...options,
          body: amount != null && amount !== '' ? { amount } : undefined,
        })) as ApplyStoreCredit,

      /**
       * Remove store credit from the cart
       * @param cartId - Cart prefixed ID
       * @example
       * ```ts
       * const cart = await client.carts.storeCredits.remove('cart_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/carts/remove-store-credit | API reference}
       */
      remove: (cartId: string, options?: RequestOptions): Promise<Cart> =>
        this.request<Cart>('DELETE', `/carts/${cartId}/store_credits`, options),
    },
  }

  // ============================================
  // Orders (post-purchase, read-only)
  // ============================================

  readonly orders = {
    /**
     * Get a completed order by prefixed ID.
     * Accessible via JWT (authenticated users) or spreeToken (guests).
     *
     * Also accepts the id of the cart the checkout was placed from — the
     * handle a storefront still holds on its confirmation page. A checkout
     * that reached several sellers resolves there to the group of orders it
     * produced rather than to any one of them, exactly as `carts.complete`
     * answered it; narrow the result with `isOrderGroup`.
     *
     * @example
     * ```ts
     * const order = await client.orders.get(
     *   'or_abc123',
     *   {},
     *   {
     *     spreeToken: '<order-token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/get-an-order | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<Order | OrderGroup> =>
      this.request<Order | OrderGroup>('GET', `/orders/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * Returns the customer opened on this order.
     *
     * Opening one is all a customer can do — approving, receiving and
     * refunding are the merchant's, through the Admin API. Whether they may
     * open one at all is store policy, enforced by a `returns.create.validate`
     * handler on the server; a rejected request comes back as a 422.
     */
    returns: {
      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/list-returns | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<ReturnFilters, ReturnSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Return>> =>
        this.request<PaginatedResponse<Return>>('GET', `/orders/${orderId}/returns`, {
          ...options,
          params: params ? transformListParams({ ...params }) : undefined,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/get-a-return | API reference}
       */
      get: (
        orderId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('GET', `/orders/${orderId}/returns/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @param params.items the fulfilled units coming back. `fulfillment_item_id`
       *   rather than a line item id, because a return is against a shipped unit.
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/open-a-return | API reference}
       */
      create: (
        orderId: string,
        params: CreateReturnParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('POST', `/orders/${orderId}/returns`, {
          ...options,
          body: params,
        }),

      /**
       * The prepaid return label the merchant bought, if there is one — the
       * path to fetch it from. The bytes are streamed through the API rather
       * than served from storage, so fetch this with the customer's
       * credentials and drive the browser download from a Blob; a 404 means no
       * label was bought.
       */
      labelPath: (orderId: string, id: string): string =>
        `/api/v3/store/orders/${orderId}/returns/${id}/label`,
    },

    /**
     * The order's invoices, receipts and credit notes. Download each from its
     * `download_url` with the customer's credentials: files are streamed
     * through the API, never served from storage.
     */
    invoices: {
      /**
       * @example
       * ```ts
       * const { data: invoices } = await client.orders.invoices.list(
       *   'or_abc123',
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/list-the-orders-invoices | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<InvoiceFilters, InvoiceSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Invoice>> =>
        this.request<PaginatedResponse<Invoice>>('GET', `/orders/${orderId}/invoices`, {
          ...options,
          params: params ? transformListParams({ ...params }) : undefined,
        }),
    },

    /**
     * Asking for an invoice on an order bought as a private buyer. Accepted
     * within the store's request window while the order has no invoice.
     */
    invoiceRequests: {
      /**
       * @example
       * ```ts
       * const { data: invoiceRequests } = await client.orders.invoiceRequests.list('or_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/list-the-orders-invoice-requests | API reference}
       */
      list: (
        orderId: string,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<InvoiceRequest>> =>
        this.request<PaginatedResponse<InvoiceRequest>>(
          'GET',
          `/orders/${orderId}/invoice_requests`,
          options,
        ),

      /**
       * @example
       * ```ts
       * const invoiceRequest = await client.orders.invoiceRequests.create(
       *   'or_abc123',
       *   { company_name: 'Acme GmbH', tax_id: 'DE123456789' },
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/request-an-invoice | API reference}
       */
      create: (
        orderId: string,
        params: CreateInvoiceRequestParams,
        options?: RequestOptions,
      ): Promise<InvoiceRequest> =>
        this.request<InvoiceRequest>('POST', `/orders/${orderId}/invoice_requests`, {
          ...options,
          body: params,
        }),
    },

    /**
     * Documents on the order: those the merchant made visible, and the
     * customer's own. Add one by uploading the file with `upload`, then
     * passing its `signed_id` to `create`.
     */
    documents: {
      /**
       * @example
       * ```ts
       * const { data: documents } = await client.orders.documents.list(
       *   'or_abc123',
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/list-the-orders-documents | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<OrderDocumentFilters, OrderDocumentSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<OrderDocument>> =>
        this.request<PaginatedResponse<OrderDocument>>('GET', `/orders/${orderId}/documents`, {
          ...options,
          params: params ? transformListParams({ ...params }) : undefined,
        }),

      /**
       * Stores the file privately and answers with the `signed_id` to send to `create`.
       *
       * @example
       * ```ts
       * declare const file: Blob
       *
       * const upload = await client.orders.documents.upload('or_abc123', file, {}, { token: '<token>' })
       * const document = await client.orders.documents.create(
       *   'or_abc123',
       *   { label: 'Purchase order 4471', file_signed_id: upload.signed_id },
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/prepare-a-document-upload | API reference}
       */
      upload: (
        orderId: string,
        file: Blob,
        uploadOptions?: Omit<UploadFileOptions, 'visibility' | 'method'>,
        options?: RequestOptions,
      ): Promise<FileUpload> =>
        uploadFile<FileUpload>(
          (body) =>
            this.request<FileUpload>('POST', `/orders/${orderId}/documents/upload`, {
              ...options,
              body: body as FileUploadCreateParams,
            }),
          file,
          { ...uploadOptions, visibility: 'private' },
        ),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/add-a-document-to-the-order | API reference}
       */
      create: (
        orderId: string,
        params: CreateOrderDocumentParams,
        options?: RequestOptions,
      ): Promise<OrderDocument> =>
        this.request<OrderDocument>('POST', `/orders/${orderId}/documents`, {
          ...options,
          body: params,
        }),
    },

    /**
     * Claims the customer filed on this order — a damaged, missing or wrong
     * item. Nothing has to come back, so unlike a return this works whether or
     * not the order shipped. Approving, denying and resolving are the
     * merchant's.
     */
    claims: {
      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/list-claims | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<ClaimFilters, ClaimSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Claim>> =>
        this.request<PaginatedResponse<Claim>>('GET', `/orders/${orderId}/claims`, {
          ...options,
          params: params ? transformListParams({ ...params }) : undefined,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/get-a-claim | API reference}
       */
      get: (
        orderId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('GET', `/orders/${orderId}/claims/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @param params.reason_id one of the store's claim reasons
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/orders/open-a-claim | API reference}
       */
      create: (
        orderId: string,
        params: CreateClaimParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('POST', `/orders/${orderId}/claims`, {
          ...options,
          body: params,
        }),
    },
  }

  // ============================================
  // Customer
  // ============================================

  readonly customers = {
    /**
     * Register a new customer account
     *
     * @example
     * ```ts
     * const auth = await client.customers.create({
     *   email: 'newuser@example.com',
     *   password: 'password123',
     *   password_confirmation: 'password123',
     *   first_name: 'John',
     *   last_name: 'Doe',
     *   phone: '+1234567890',
     *   accepts_email_marketing: true,
     *   metadata: { source: 'storefront' },
     *   // Fields the customer filled in at registration. Each key is the `full_key`
     *   // of a definition from `client.customFieldDefinitions.list()`.
     *   custom_fields: [
     *     { key: 'profile.birthday', value: '1990-05-14' },
     *     { key: 'profile.preferred_contact', value: 'email' },
     *   ],
     *   // Leave out unless the customer also registers a company, where the store's
     *   // `company_registration` is on.
     *   company: {
     *     name: 'Nowak Tools sp. z o.o.',
     *     registration: { vat_number: 'PL1234567890' },
     *   },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/register-a-new-customer | API reference}
     */
    create: (params: RegisterParams, options?: RequestOptions): Promise<CustomerRegistration> =>
      this.request<CustomerRegistration>('POST', '/customers', { ...options, body: params }),
  }

  // ============================================
  // Newsletter Subscribers
  // ============================================

  readonly newsletterSubscribers = {
    /**
     * Subscribe an email address to the newsletter for the current store.
     * Guests get an unverified record; pass a JWT via `options.token` to link
     * to a customer (auto-verifies when the JWT email matches `params.email`).
     * `redirect_url` is dropped from the webhook payload when it's not in the
     * store's allowed origins.
     *
     * @example
     * ```ts
     * const subscriber = await client.newsletterSubscribers.create({
     *   email: 'subscriber@example.com',
     *   redirect_url: 'https://your-store.com/newsletter/confirm',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/newsletter-subscribers/subscribe-to-the-newsletter | API reference}
     */
    create: (
      params: CreateNewsletterSubscriberParams,
      options?: RequestOptions,
    ): Promise<NewsletterSubscriber> =>
      this.request<NewsletterSubscriber>('POST', '/newsletter_subscribers', {
        ...options,
        body: params,
      }),

    /**
     * Confirm a pending subscription using the token from the confirmation email.
     *
     * @example
     * ```ts
     * const subscriber = await client.newsletterSubscribers.verify({
     *   token: 'abc123def456',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/newsletter-subscribers/verify-a-newsletter-subscription | API reference}
     */
    verify: (
      params: VerifyNewsletterSubscriberParams,
      options?: RequestOptions,
    ): Promise<NewsletterSubscriber> =>
      this.request<NewsletterSubscriber>('POST', '/newsletter_subscribers/verify', {
        ...options,
        body: params,
      }),

    /**
     * Request an unsubscribe link for an email address. When a subscriber
     * exists, a `newsletter_subscriber.unsubscribe_requested` webhook event
     * fires carrying the unsubscribe token; the response is always 202 to
     * prevent email enumeration. `redirect_url` is dropped from the webhook
     * payload when it's not in the store's allowed origins.
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/newsletter-subscribers/request-an-unsubscribe-token | API reference}
     */
    requestUnsubscribe: (
      params: RequestNewsletterUnsubscribeParams,
      options?: RequestOptions,
    ): Promise<void> =>
      this.request<void>('POST', '/newsletter_subscribers/request_unsubscribe', {
        ...options,
        body: params,
      }),

    /**
     * Unsubscribe from the newsletter. Pass a JWT via `options.token` for a
     * signed-in customer removing their own subscription (its id comes from
     * `customer.newsletter_subscriber` on GET /customers/me), or
     * `params.token` with the unsubscribe token from an email link.
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/newsletter-subscribers/unsubscribe-from-the-newsletter | API reference}
     */
    delete: (id: string, params?: { token?: string }, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/newsletter_subscribers/${id}`, {
        ...options,
        params: params?.token ? { token: params.token } : undefined,
      }),
  }

  readonly customer = {
    /**
     * Get current customer profile
     *
     * @example
     * ```ts
     * const customer = await client.customer.get({
     *   token: '<token>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-current-customer-profile | API reference}
     */
    get: (options?: RequestOptions): Promise<Customer> =>
      this.request<Customer>('GET', '/customers/me', options),

    /**
     * Update current customer profile
     *
     * @example
     * ```ts
     * const customer = await client.customer.update(
     *   {
     *     first_name: 'John',
     *     last_name: 'Doe',
     *     metadata: { preferred_contact: 'email' },
     *   },
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/update-current-customer-profile | API reference}
     */
    update: (params: UpdateCustomerParams, options?: RequestOptions): Promise<Customer> =>
      this.request<Customer>('PATCH', '/customers/me', {
        ...options,
        body: params,
      }),

    /**
     * Nested resource: Addresses
     */
    addresses: {
      /**
       * List customer addresses
       *
       * @example
       * ```ts
       * const addresses = await client.customer.addresses.list(
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/list-customer-addresses | API reference}
       */
      list: (
        params?: ListParams<AddressFilters, AddressSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Address>> =>
        this.request<PaginatedResponse<Address>>('GET', '/customers/me/addresses', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Get an address by ID
       *
       * @example
       * ```ts
       * const address = await client.customer.addresses.get('addr_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-an-address | API reference}
       */
      get: (id: string, options?: RequestOptions): Promise<Address> =>
        this.request<Address>('GET', `/customers/me/addresses/${id}`, options),

      /**
       * Create an address
       *
       * @example
       * ```ts
       * const address = await client.customer.addresses.create(
       *   {
       *     first_name: 'John',
       *     last_name: 'Doe',
       *     address1: '123 Main St',
       *     city: 'New York',
       *     postal_code: '10001',
       *     country_code: 'US',
       *     state_abbr: 'NY',
       *     phone: '+1 555 123 4567',
       *   },
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/create-an-address | API reference}
       */
      create: (params: AddressCreateParams, options?: RequestOptions): Promise<Address> =>
        this.request<Address>('POST', '/customers/me/addresses', {
          ...options,
          body: params,
        }),

      /**
       * Update an address
       *
       * @example
       * ```ts
       * const address = await client.customer.addresses.update(
       *   'addr_abc123',
       *   {
       *     city: 'Los Angeles',
       *   },
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/update-an-address | API reference}
       */
      update: (
        id: string,
        params: AddressUpdateParams,
        options?: RequestOptions,
      ): Promise<Address> =>
        this.request<Address>('PATCH', `/customers/me/addresses/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * Delete an address
       *
       * @example
       * ```ts
       * await client.customer.addresses.delete('addr_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/delete-an-address | API reference}
       */
      delete: (id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/me/addresses/${id}`, options),
    },

    /**
     * Nested resource: GDPR data requests (a copy of the customer's data, or its erasure)
     */
    dataRequests: {
      /**
       * List the customer's data requests, most recent first
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/list-data-requests | API reference}
       */
      list: (
        params?: ListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<DataRequest>> =>
        this.request<PaginatedResponse<DataRequest>>('GET', '/customers/me/data_requests', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Get one of the customer's data requests. Never carries the download
       * link: that goes only to the holder of the emailed confirmation token.
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-a-data-request | API reference}
       */
      get: (id: string, options?: RequestOptions): Promise<DataRequest> =>
        this.request<DataRequest>('GET', `/customers/me/data_requests/${id}`, options),

      /**
       * Open a data request. Nothing happens until it is confirmed from the
       * link emailed to the customer's address, which opens `redirect_url`
       * with the token appended (see `client.dataRequests.confirm`). Erasure
       * needs `current_password`.
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/open-a-data-request | API reference}
       */
      create: (params?: CreateDataRequestParams, options?: RequestOptions): Promise<DataRequest> =>
        this.request<DataRequest>('POST', '/customers/me/data_requests', {
          ...options,
          body: params,
        }),
    },

    /**
     * Nested resource: the applications the customer connected to their account
     */
    oauthGrants: {
      /**
       * List the applications that can act for the customer in this store, one
       * entry per application, most recent first
       *
       * @example
       * ```ts
       * const grants = await client.customer.oauthGrants.list(
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/list-connected-applications | API reference}
       */
      list: (
        params?: ListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<OauthGrant>> =>
        this.request<PaginatedResponse<OauthGrant>>('GET', '/customers/me/oauth_grants', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Disconnect an application. Ends all its access to the customer's
       * account in this store at once.
       *
       * @example
       * ```ts
       * await client.customer.oauthGrants.delete('oauthtok_UkLWZg9DAJ', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/disconnect-an-application | API reference}
       */
      delete: (id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/me/oauth_grants/${id}`, options),
    },

    /**
     * Nested resource: Credit Cards
     */
    creditCards: {
      /**
       * List customer credit cards
       *
       * @example
       * ```ts
       * const cards = await client.customer.creditCards.list(
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/list-saved-credit-cards | API reference}
       */
      list: (
        params?: ListParams<CreditCardFilters, CreditCardSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CreditCard>> =>
        this.request<PaginatedResponse<CreditCard>>('GET', '/customers/me/credit_cards', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Get a credit card by ID
       *
       * @example
       * ```ts
       * const card = await client.customer.creditCards.get('card_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-a-credit-card | API reference}
       */
      get: (id: string, options?: RequestOptions): Promise<CreditCard> =>
        this.request<CreditCard>('GET', `/customers/me/credit_cards/${id}`, options),

      /**
       * Delete a credit card
       *
       * @example
       * ```ts
       * await client.customer.creditCards.delete('card_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/delete-a-credit-card | API reference}
       */
      delete: (id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/me/credit_cards/${id}`, options),
    },

    /**
     * Nested resource: Gift Cards
     */
    giftCards: {
      /**
       * List customer gift cards
       * Returns gift cards associated with the current user, ordered by newest first
       *
       * @example
       * ```ts
       * const giftCards = await client.customer.giftCards.list(
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/list-gift-cards | API reference}
       */
      list: (
        params?: ListParams<GiftCardFilters, GiftCardSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<GiftCard>> =>
        this.request<PaginatedResponse<GiftCard>>('GET', '/customers/me/gift_cards', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Get a gift card by ID
       *
       * @example
       * ```ts
       * const giftCard = await client.customer.giftCards.get('gc_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-a-gift-card | API reference}
       */
      get: (id: string, options?: RequestOptions): Promise<GiftCard> =>
        this.request<GiftCard>('GET', `/customers/me/gift_cards/${id}`, options),
    },

    /**
     * Nested resource: Store Credits
     */
    storeCredits: {
      /**
       * List store credits for the authenticated customer.
       * Filtered by current store and currency.
       * Supports Ransack filtering (e.g. `q[amount_remaining_gt]: 0`).
       *
       * @example
       * ```ts
       * const credits = await client.customer.storeCredits.list(
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/list-store-credits | API reference}
       */
      list: (
        params?: ListParams<StoreCreditFilters, StoreCreditSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<StoreCredit>> =>
        this.request<PaginatedResponse<StoreCredit>>('GET', '/customers/me/store_credits', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Get a store credit by ID
       *
       * @example
       * ```ts
       * const credit = await client.customer.storeCredits.get('credit_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-a-store-credit | API reference}
       */
      get: (id: string, options?: RequestOptions): Promise<StoreCredit> =>
        this.request<StoreCredit>('GET', `/customers/me/store_credits/${id}`, options),
    },

    /**
     * Nested resource: Digital Links
     *
     * Everything the signed-in customer can download, across all their
     * completed orders — the data behind a "my downloads" page.
     */
    digitalLinks: {
      /**
       * List the customer's downloads, newest first.
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/digital-links/list-my-digital-links | API reference}
       */
      list: (
        params?: ListParams<DigitalLinkFilters, DigitalLinkSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<DigitalLink>> =>
        this.request<PaginatedResponse<DigitalLink>>('GET', '/customers/me/digital_links', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Get one download by ID. Each record carries a `download_url` — point the
       * browser at it; the response redirects to short-lived storage, so follow
       * redirects rather than reading the body.
       */
      get: (id: string, options?: RequestOptions): Promise<DigitalLink> =>
        this.request<DigitalLink>('GET', `/customers/me/digital_links/${id}`, options),
    },

    /**
     * Nested resource: Orders (customer order history)
     */
    orders: {
      /**
       * List completed orders for the authenticated customer
       *
       * @example
       * ```ts
       * const orders = await client.customer.orders.list(
       *   {
       *     completed_at_gt: '2026-01-01',
       *     sort: '-completed_at',
       *   },
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/list-orders | API reference}
       */
      list: (
        params?: OrderListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Order>> =>
        this.request<PaginatedResponse<Order>>('GET', '/customers/me/orders', {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * Get a completed order by prefixed ID
       *
       * @example
       * ```ts
       * const order = await client.customer.orders.get(
       *   'or_abc123',
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-an-order | API reference}
       */
      get: (
        id: string,
        params?: { expand?: string[]; fields?: string[] },
        options?: RequestOptions,
      ): Promise<Order> =>
        this.request<Order>('GET', `/customers/me/orders/${id}`, {
          ...options,
          params: getParams(params),
        }),
    },

    /**
     * Nested resource: Payment Setup Sessions (save payment methods for future use)
     */
    paymentSetupSessions: {
      /**
       * Create a payment setup session
       * Delegates to the payment gateway to initialize a setup flow for saving a payment method
       *
       * @example
       * ```ts
       * const session = await client.customer.paymentSetupSessions.create(
       *   {
       *     payment_method_id: 'pm_abc123',
       *   },
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/create-payment-setup-session | API reference}
       */
      create: (
        params: CreatePaymentSetupSessionParams,
        options?: RequestOptions,
      ): Promise<PaymentSetupSession> =>
        this.request<PaymentSetupSession>('POST', '/customers/me/payment_setup_sessions', {
          ...options,
          body: params,
        }),

      /**
       * Get a payment setup session by ID
       *
       * @example
       * ```ts
       * const session = await client.customer.paymentSetupSessions.get('pss_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-payment-setup-session | API reference}
       */
      get: (id: string, options?: RequestOptions): Promise<PaymentSetupSession> =>
        this.request<PaymentSetupSession>(
          'GET',
          `/customers/me/payment_setup_sessions/${id}`,
          options,
        ),

      /**
       * Complete a payment setup session
       * Confirms the setup with the provider, resulting in a saved payment method
       *
       * @example
       * ```ts
       * const session = await client.customer.paymentSetupSessions.complete(
       *   'pss_abc123',
       *   {},
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/complete-payment-setup-session | API reference}
       */
      complete: (
        id: string,
        params?: CompletePaymentSetupSessionParams,
        options?: RequestOptions,
      ): Promise<PaymentSetupSession> =>
        this.request<PaymentSetupSession>(
          'PATCH',
          `/customers/me/payment_setup_sessions/${id}/complete`,
          { ...options, body: params },
        ),
    },
  }

  // ============================================
  // OAuth consent
  // ============================================

  /**
   * The consent step of connecting an application, such as a shopping agent,
   * to a customer's account. The storefront's `/account/authorize` page passes
   * on the query string it was opened with. Needs a signed-in customer.
   */
  readonly oauth = {
    /**
     * Describe what an application asks for, to show the customer
     *
     * @example
     * ```ts
     * const request = await client.oauth.authorization(
     *   {
     *     client_id: 'https://agent.example/client.json',
     *     redirect_uri: 'https://agent.example/callback',
     *     response_type: 'code',
     *     scope: 'dev.ucp.shopping.order:read dev.ucp.shopping.cart:manage',
     *     state: 'af0ifjsldkj',
     *     code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
     *     code_challenge_method: 'S256',
     *     resource: 'https://your-store.com/mcp',
     *   },
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/describe-what-an-application-is-asking-for | API reference}
     */
    authorization: (
      params: OauthAuthorizationParams,
      options?: RequestOptions,
    ): Promise<OauthConsentRequest> =>
      this.request<OauthConsentRequest>('GET', '/oauth/authorize', {
        ...options,
        params: { ...params },
      }),

    /**
     * Approve the request. Send the browser to the returned `redirect_uri`.
     *
     * @example
     * ```ts
     * const redirect = await client.oauth.approve(
     *   {
     *     client_id: 'https://agent.example/client.json',
     *     redirect_uri: 'https://agent.example/callback',
     *     response_type: 'code',
     *     scope: 'dev.ucp.shopping.order:read dev.ucp.shopping.cart:manage',
     *     state: 'af0ifjsldkj',
     *     code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
     *     code_challenge_method: 'S256',
     *     resource: 'https://your-store.com/mcp',
     *   },
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/approve-an-applications-request | API reference}
     */
    approve: (params: OauthAuthorizationParams, options?: RequestOptions): Promise<OauthRedirect> =>
      this.request<OauthRedirect>('POST', '/oauth/authorize', { ...options, body: params }),

    /**
     * Deny the request. Send the browser to the returned `redirect_uri`, which
     * tells the application.
     *
     * @example
     * ```ts
     * const redirect = await client.oauth.deny(
     *   {
     *     client_id: 'https://agent.example/client.json',
     *     redirect_uri: 'https://agent.example/callback',
     *     response_type: 'code',
     *     scope: 'dev.ucp.shopping.order:read dev.ucp.shopping.cart:manage',
     *     state: 'af0ifjsldkj',
     *     code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
     *     code_challenge_method: 'S256',
     *     resource: 'https://your-store.com/mcp',
     *   },
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/deny-an-applications-request | API reference}
     */
    deny: (params: OauthAuthorizationParams, options?: RequestOptions): Promise<OauthRedirect> =>
      this.request<OauthRedirect>('DELETE', '/oauth/authorize', {
        ...options,
        params: { ...params },
      }),
  }

  // ============================================
  // Data Requests (by confirmation token)
  // ============================================

  readonly dataRequests = {
    /**
     * Get the data request a confirmation token belongs to, with the download
     * link once the export is ready. Needs no signed-in customer.
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/get-a-data-request-by-its-confirmation-token | API reference}
     */
    get: (token: string, options?: RequestOptions): Promise<DataRequest> =>
      this.request<DataRequest>('GET', `/data_requests/${encodeURIComponent(token)}`, options),

    /**
     * Confirm a data request with the token from the confirmation email, and
     * start the work. Call it when the person presses a button, never on page
     * load: some mail scanners open links and run the page's scripts.
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/customers/confirm-a-data-request | API reference}
     */
    confirm: (token: string, options?: RequestOptions): Promise<DataRequest> =>
      this.request<DataRequest>(
        'POST',
        `/data_requests/${encodeURIComponent(token)}/confirmation`,
        options,
      ),
  }

  // ============================================
  // Password Resets
  // ============================================

  readonly passwordResets = {
    /**
     * Request a password reset email.
     * Always succeeds (202) to prevent email enumeration.
     *
     * @example
     * ```ts
     * await client.passwordResets.create({
     *   email: 'customer@example.com',
     *   redirect_url: 'https://myshop.com/reset-password',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/authentication/request-a-password-reset | API reference}
     */
    create: (
      params: RequestPasswordResetParams,
      options?: RequestOptions,
    ): Promise<{ message: string }> =>
      this.request<{ message: string }>('POST', '/password_resets', {
        ...options,
        body: params,
      }),

    /**
     * Reset password using the token from the email.
     * Returns a JWT token on success (auto-login).
     * @param token - Password reset token from the email
     * @example
     * ```ts
     * const auth = await client.passwordResets.update('reset-token-from-email', {
     *   password: 'newsecurepassword',
     *   password_confirmation: 'newsecurepassword',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/authentication/reset-password-with-token | API reference}
     */
    update: (
      token: string,
      params: ResetPasswordParams,
      options?: RequestOptions,
    ): Promise<AuthTokens> =>
      this.request<AuthTokens>('PATCH', `/password_resets/${token}`, { ...options, body: params }),
  }

  // ============================================
  // Email Confirmations
  // ============================================

  readonly emailConfirmations = {
    /**
     * Send the confirmation email again to a customer who has to confirm their
     * address: signing in fails with `email_confirmation_required`, or
     * `pricing_access` says so for a company they registered.
     * Always succeeds (202), whether or not an email was sent, so it never
     * tells which addresses have an account.
     *
     * @example
     * ```ts
     * await client.emailConfirmations.create({
     *   email: 'customer@example.com',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/authentication/request-an-email-confirmation | API reference}
     */
    create: (
      params: RequestEmailConfirmationParams,
      options?: RequestOptions,
    ): Promise<{ message: string }> =>
      this.request<{ message: string }>('POST', '/email_confirmations', {
        ...options,
        body: params,
      }),

    /**
     * Confirm an email address with the token from the email. Call it when the
     * person presses a button, never on page load: some mail scanners open
     * links and run the page's scripts. It signs nobody in, and a token works
     * once.
     *
     * @param token - Confirmation token from the email
     * @example
     * ```ts
     * await client.emailConfirmations.confirm('confirmation-token-from-email')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/authentication/confirm-an-email-address | API reference}
     */
    confirm: (token: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('PATCH', `/email_confirmations/${encodeURIComponent(token)}`, options),
  }

  // ============================================
  // Companies (B2B self-service)
  // ============================================

  /**
   * The signed-in buyer's company directory. Every endpoint requires a
   * customer JWT and standing over the node — a membership on it or an
   * ancestor. What a member may do there comes from their company role:
   * each company carries the buyer's `permissions`, which a storefront gates
   * its pages on.
   */
  readonly account = {
    /**
     * The buyer's memberships, each with its node and ancestor path.
     *
     * @example
     * ```ts
     * // The buyer's memberships, each carrying its node and the path above it.
     * const { data: memberships } = await client.account.companies({ token: '<token>' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-my-company-memberships | API reference}
     */
    companies: (
      options?: RequestOptions,
    ): Promise<{ data: Array<CompanyMembership & { company: Company }> }> =>
      this.request<{ data: Array<CompanyMembership & { company: Company }> }>(
        'GET',
        '/account/companies',
        options,
      ),
  }

  readonly companies = {
    /**
     * Registers a company and makes the signed-in customer its first member,
     * with the Admin role. Send the answers from your registration form in
     * `registration`. A customer can register one company per store.
     *
     * Fails with the code `company_registration_disabled` unless the store
     * takes registrations: check `company_registration` from `store.get()`.
     *
     * @example
     * ```ts
     * const company = await client.companies.create(
     *   {
     *     name: 'Nowak Tools sp. z o.o.',
     *     registration: { vat_number: 'PL1234567890', employees: '50' },
     *     // Company fields the store asks for. Each key is the `full_key` of a
     *     // definition from `client.customFieldDefinitions.list()`.
     *     custom_fields: [{ key: 'profile.industry', value: 'Construction' }],
     *   },
     *   { token: '<token>' },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/register-a-company | API reference}
     */
    create: (params: RegisterCompanyParams, options?: RequestOptions): Promise<Company> =>
      this.request<Company>('POST', '/companies', { ...options, body: params }),

    /**
     * Every company the buyer may act for, divisions below their own
     * companies included, each with the buyer's `permissions` on it.
     *
     * @example
     * ```ts
     * // Every company the buyer may act for, divisions included. Gate pages on
     * // `permissions`, never on a role name.
     * const { data: companies } = await client.companies.list({}, { token: '<token>' })
     * const canManageMembers = companies[0]?.permissions?.includes('write_company_members')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-my-companies | API reference}
     */
    list: (
      params?: ListParams<CompanyFilters, CompanySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Company>> =>
      this.request<PaginatedResponse<Company>>('GET', '/companies', {
        ...options,
        params: transformListParams({ ...params }),
      }),

    /**
     * @example
     * ```ts
     * const company = await client.companies.get('comp_86Rf07xd4z', { token: '<token>' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/get-a-company-node | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Company> =>
      this.request<Company>('GET', `/companies/${id}`, options),

    /**
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/update-a-company-node | API reference}
     */
    update: (id: string, params: UpdateCompanyParams, options?: RequestOptions): Promise<Company> =>
      this.request<Company>('PATCH', `/companies/${id}`, { ...options, body: params }),

    addresses: {
      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-the-company-address-book | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<AddressFilters, AddressSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Address>> =>
        this.request<PaginatedResponse<Address>>('GET', `/companies/${companyId}/addresses`, {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/add-an-address-book-entry | API reference}
       */
      create: (
        companyId: string,
        params: CompanyAddressCreateParams,
        options?: RequestOptions,
      ): Promise<Address> =>
        this.request<Address>('POST', `/companies/${companyId}/addresses`, {
          ...options,
          body: params,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/update-an-address-book-entry | API reference}
       */
      update: (
        companyId: string,
        id: string,
        params: CompanyAddressUpdateParams,
        options?: RequestOptions,
      ): Promise<Address> =>
        this.request<Address>('PATCH', `/companies/${companyId}/addresses/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/remove-an-address-book-entry | API reference}
       */
      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/addresses/${id}`, options),
    },

    /** The company's tax numbers, one per kind. Divisions hold none of their own. */
    taxIdentifiers: {
      /**
       * Lists the tax numbers that apply to a company. A division answers with
       * those of the company it belongs to.
       *
       * @example
       * ```ts
       * // A division answers with the numbers of the company it belongs to.
       * const { data: taxNumbers } = await client.companies.taxIdentifiers.list('comp_86Rf07xd4z', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-company-tax-numbers | API reference}
       */
      list: (companyId: string, options?: RequestOptions): Promise<ListResponse<TaxIdentifier>> =>
        this.request<ListResponse<TaxIdentifier>>(
          'GET',
          `/companies/${companyId}/tax_identifiers`,
          options,
        ),

      /**
       * Fails with `record_not_found` when the company has no number of this kind.
       *
       * @example
       * ```ts
       * const vat = await client.companies.taxIdentifiers.get('comp_86Rf07xd4z', 'eu_vat', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/get-a-company-tax-number | API reference}
       */
      get: (companyId: string, kind: string, options?: RequestOptions): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>('GET', `/companies/${companyId}/tax_identifier`, {
          ...options,
          params: { kind },
        }),

      /**
       * Adds the company's number of a kind, or replaces it. Needs the
       * `write_company_profile` permission. Fails with
       * `company_not_legal_entity` for a division and `company_closed` for a
       * denied or closed company.
       *
       * @example
       * ```ts
       * // Adds the company's number of this kind, or replaces it.
       * const vat = await client.companies.taxIdentifiers.set(
       *   'comp_86Rf07xd4z',
       *   { kind: 'eu_vat', value: 'DE123456788' },
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/set-a-company-tax-number | API reference}
       */
      set: (
        companyId: string,
        params: TaxIdentifierParams,
        options?: RequestOptions,
      ): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>('PUT', `/companies/${companyId}/tax_identifier`, {
          ...options,
          body: params,
        }),

      /**
       * Removes the company's number of a kind. Placed orders keep theirs.
       *
       * @example
       * ```ts
       * await client.companies.taxIdentifiers.delete('comp_86Rf07xd4z', 'eu_vat', { token: '<token>' })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/remove-a-company-tax-number | API reference}
       */
      delete: (companyId: string, kind: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/tax_identifier`, {
          ...options,
          params: { kind },
        }),
    },

    /**
     * The company's exemption certificates. Members send one and may take it
     * back until the store decides; they can't edit one.
     */
    taxExemptionCertificates: {
      /**
       * @example
       * ```ts
       * const { data: certificates } = await client.companies.taxExemptionCertificates.list(
       *   'comp_86Rf07xd4z',
       *   {},
       *   { token: '<token>' },
       * )
       *
       * // `active`, not `status`, tells whether one exempts orders now.
       * const applying = certificates.filter((certificate) => certificate.active)
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-company-exemption-certificates | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<TaxExemptionCertificateFilters, TaxExemptionCertificateSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<TaxExemptionCertificate>> =>
        this.request<PaginatedResponse<TaxExemptionCertificate>>(
          'GET',
          `/companies/${companyId}/tax_exemption_certificates`,
          { ...options, params: transformListParams({ ...params }) },
        ),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/get-a-company-exemption-certificate | API reference}
       */
      get: (
        companyId: string,
        id: string,
        options?: RequestOptions,
      ): Promise<TaxExemptionCertificate> =>
        this.request<TaxExemptionCertificate>(
          'GET',
          `/companies/${companyId}/tax_exemption_certificates/${id}`,
          options,
        ),

      /**
       * Uploads the document to send with a certificate: a PDF, JPEG, PNG,
       * HEIC or WebP file of up to 10 MB. Pass the returned `signed_id` to
       * `create` as `document_signed_id`.
       *
       * @example
       * ```ts
       * declare const file: Blob
       *
       * const upload = await client.companies.taxExemptionCertificates.upload(
       *   'comp_86Rf07xd4z',
       *   file,
       *   {},
       *   { token: '<token>' },
       * )
       *
       * // Waits for the store's review, and exempts nothing until then.
       * const certificate = await client.companies.taxExemptionCertificates.create(
       *   'comp_86Rf07xd4z',
       *   {
       *     certificate_number: 'TX-RESALE-0042',
       *     tax_exemption_reason_id: 'txr_86Rf07xd4z',
       *     country_code: 'US',
       *     state_code: 'TX',
       *     document_signed_id: upload.signed_id,
       *   },
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/prepare-a-certificate-document-upload | API reference}
       */
      upload: (
        companyId: string,
        file: Blob,
        uploadOptions?: Omit<UploadFileOptions, 'visibility' | 'method'>,
        options?: RequestOptions,
      ): Promise<FileUpload> =>
        uploadFile<FileUpload>(
          (body) =>
            this.request<FileUpload>(
              'POST',
              `/companies/${companyId}/tax_exemption_certificates/upload`,
              { ...options, body: body as FileUploadCreateParams },
            ),
          file,
          { ...uploadOptions, visibility: 'private' },
        ),

      /**
       * Sends a certificate to the store for review. Needs the
       * `write_company_profile` permission. Fails with
       * `company_not_legal_entity` for a division, `company_closed` for a
       * denied or closed company, and
       * `tax_exemption_certificate_limit_reached` when five already wait.
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/send-a-company-exemption-certificate | API reference}
       */
      create: (
        companyId: string,
        params: CreateTaxExemptionCertificateParams,
        options?: RequestOptions,
      ): Promise<TaxExemptionCertificate> =>
        this.request<TaxExemptionCertificate>(
          'POST',
          `/companies/${companyId}/tax_exemption_certificates`,
          { ...options, body: params },
        ),

      /**
       * Takes back a certificate that still waits for review. Fails with
       * `tax_exemption_certificate_not_withdrawable` for any other.
       *
       * @example
       * ```ts
       * await client.companies.taxExemptionCertificates.withdraw('comp_86Rf07xd4z', 'cert_86Rf07xd4z', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/withdraw-a-company-exemption-certificate | API reference}
       */
      withdraw: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>(
          'DELETE',
          `/companies/${companyId}/tax_exemption_certificates/${id}`,
          options,
        ),
    },

    members: {
      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-company-members | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<CompanyMembershipFilters, CompanyMembershipSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CompanyMembership>> =>
        this.request<PaginatedResponse<CompanyMembership>>(
          'GET',
          `/companies/${companyId}/members`,
          {
            ...options,
            params: transformListParams({ ...params }),
          },
        ),

      /**
       * Invites a person by email. Even an existing customer joins only by
       * accepting the emailed invitation, so this always returns the
       * invitation.
       *
       * @example
       * ```ts
       * // Always an emailed invitation (cinv_…), even for an existing customer.
       * const invitation = await client.companies.members.create(
       *   'comp_86Rf07xd4z',
       *   { customer_email: 'colleague@acme.test' },
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/add-a-member-by-email | API reference}
       */
      create: (
        companyId: string,
        params: AddCompanyMemberParams,
        options?: RequestOptions,
      ): Promise<CompanyInvitation> =>
        this.request<CompanyInvitation>('POST', `/companies/${companyId}/members`, {
          ...options,
          body: params,
        }),

      /**
       * Gives a member another of the company's roles.
       *
       * @example
       * ```ts
       * const member = await client.companies.members.update(
       *   'comp_86Rf07xd4z',
       *   'cmem_UkLWZg9DAJ',
       *   { role_id: 'crole_k5nR8xLq' },
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/change-a-member-role | API reference}
       */
      update: (
        companyId: string,
        id: string,
        params: UpdateCompanyMemberParams,
        options?: RequestOptions,
      ): Promise<CompanyMembership> =>
        this.request<CompanyMembership>('PATCH', `/companies/${companyId}/members/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * Removes a member, or lets the signed-in buyer leave. The customer
       * account is untouched.
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/remove-a-member | API reference}
       */
      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/members/${id}`, options),
    },

    /** The company roles the signed-in member may give, read only. */
    roles: {
      /**
       * @example
       * ```ts
       * // The roles the signed-in member may give, for a role picker.
       * const { data: roles } = await client.companies.roles.list(
       *   'comp_86Rf07xd4z',
       *   {},
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-the-roles-i-can-give | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<CompanyRoleFilters, CompanyRoleSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CompanyRole>> =>
        this.request<PaginatedResponse<CompanyRole>>('GET', `/companies/${companyId}/roles`, {
          ...options,
          params: transformListParams({ ...params }),
        }),
    },

    invitations: {
      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-pending-company-invitations | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<CompanyInvitationFilters, CompanyInvitationSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CompanyInvitation>> =>
        this.request<PaginatedResponse<CompanyInvitation>>(
          'GET',
          `/companies/${companyId}/invitations`,
          { ...options, params: transformListParams({ ...params }) },
        ),

      /**
       * Revokes a pending invitation; its token then stops resolving.
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/revoke-an-invitation | API reference}
       */
      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/invitations/${id}`, options),
    },

    /** Completed purchases across the node's subtree. */
    orders: {
      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-the-company-purchases | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<OrderFilters, OrderSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Order>> =>
        this.request<PaginatedResponse<Order>>('GET', `/companies/${companyId}/orders`, {
          ...options,
          params: transformListParams({ ...params }),
        }),

      /**
       * One of the company's orders, whoever placed it. Without
       * `read_company_orders` only the signed-in buyer's own are found. Takes
       * the id of the order, of its cart, or of its order group.
       *
       * @example
       * ```ts
       * // Whoever placed it. Compare `order.buyer?.id` with the signed-in customer's id.
       * const order = await client.companies.orders.get(
       *   'comp_86Rf07xd4z',
       *   'or_abc123',
       *   {},
       *   { token: '<token>' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/get-a-company-purchase | API reference}
       */
      get: (
        companyId: string,
        id: string,
        params?: { expand?: string[]; fields?: string[] },
        options?: RequestOptions,
      ): Promise<Order | OrderGroup> =>
        this.request<Order | OrderGroup>('GET', `/companies/${companyId}/orders/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * The invoices, receipts and credit notes on one of the company's
       * orders. Download each from its `download_url` with the signed-in
       * buyer's credentials.
       */
      invoices: {
        /**
         * @example
         * ```ts
         * const { data: invoices } = await client.companies.orders.invoices.list(
         *   'comp_86Rf07xd4z',
         *   'or_abc123',
         *   {},
         *   { token: '<token>' },
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-a-company-purchases-invoices | API reference}
         */
        list: (
          companyId: string,
          orderId: string,
          params?: ListParams<InvoiceFilters, InvoiceSort>,
          options?: RequestOptions,
        ): Promise<PaginatedResponse<Invoice>> =>
          this.request<PaginatedResponse<Invoice>>(
            'GET',
            `/companies/${companyId}/orders/${orderId}/invoices`,
            { ...options, params: transformListParams({ ...params }) },
          ),
      },

      /**
       * The documents the merchant shared on one of the company's orders. What
       * the buyer uploaded themselves is listed only for the buyer.
       */
      documents: {
        /**
         * @example
         * ```ts
         * const { data: documents } = await client.companies.orders.documents.list(
         *   'comp_86Rf07xd4z',
         *   'or_abc123',
         *   {},
         *   { token: '<token>' },
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/list-a-company-purchases-documents | API reference}
         */
        list: (
          companyId: string,
          orderId: string,
          params?: ListParams<OrderDocumentFilters, OrderDocumentSort>,
          options?: RequestOptions,
        ): Promise<PaginatedResponse<OrderDocument>> =>
          this.request<PaginatedResponse<OrderDocument>>(
            'GET',
            `/companies/${companyId}/orders/${orderId}/documents`,
            { ...options, params: transformListParams({ ...params }) },
          ),
      },
    },
  }

  /**
   * Invitations: members revoke by prefixed id; invitees look up and accept
   * by the plaintext token from the invite email (no authentication needed —
   * the token is the credential, and acceptance may register the account).
   */
  readonly companyInvitations = {
    /**
     * Pass `expand: ['company']` to get the company the invitation is to.
     *
     * A token that no longer works throws a `404` `SpreeError` whose `code` says
     * why: `company_invitation_accepted`, `company_invitation_revoked` or
     * `company_invitation_expired`. An unknown token is `record_not_found`.
     *
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/look-up-an-invitation | API reference}
     */
    lookup: (
      token: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<CompanyInvitation> =>
      this.request<CompanyInvitation>('GET', `/company_invitations/${token}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * Accepts by token: pass a registration payload for a new account (it is
     * created with the invited email), or call authenticated to bind the
     * invitation to the signed-in customer. Returns the created membership, and
     * the new customer's session when it registered one. A token that no longer
     * works throws the same errors as `lookup`.
     *
     * @example
     * ```ts
     * // Unauthenticated: the token from the invite email is the credential, and the
     * // registration payload creates the account with the invited address. The new
     * // customer is signed in: `token` and `refresh_token` come with the membership.
     * const membership = await client.companyInvitations.accept('<invitation-token>', {
     *   first_name: 'Ada',
     *   password: 'a-strong-password',
     *   password_confirmation: 'a-strong-password',
     *   accepts_email_marketing: true,
     *   terms_of_service: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/companies/accept-an-invitation | API reference}
     */
    accept: (
      token: string,
      params?: AcceptCompanyInvitationParams,
      options?: RequestOptions,
    ): Promise<AcceptedCompanyInvitation> =>
      this.request<AcceptedCompanyInvitation>('POST', `/company_invitations/${token}/accept`, {
        ...options,
        body: params ?? {},
      }),

    /** Revokes a pending invitation (member-authenticated, by prefixed id). */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/company_invitations/${id}`, options),
  }

  // ============================================
  // Wishlists
  // ============================================

  readonly wishlists = {
    /**
     * List wishlists
     *
     * @example
     * ```ts
     * const wishlists = await client.wishlists.list(
     *   {},
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/list-wishlists | API reference}
     */
    list: (
      params?: ListParams<WishlistFilters, WishlistSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Wishlist>> =>
      this.request<PaginatedResponse<Wishlist>>('GET', '/wishlists', {
        ...options,
        params: transformListParams({ ...params }),
      }),

    /**
     * Get a wishlist by ID
     *
     * @example
     * ```ts
     * const wishlist = await client.wishlists.get(
     *   'wl_abc123',
     *   {
     *     expand: ['items.product'],
     *   },
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/get-a-wishlist | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<Wishlist> =>
      this.request<Wishlist>('GET', `/wishlists/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * Create a wishlist
     *
     * @example
     * ```ts
     * const wishlist = await client.wishlists.create(
     *   {
     *     name: 'Birthday Ideas',
     *     is_private: true,
     *   },
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/create-a-wishlist | API reference}
     */
    create: (params: CreateWishlistParams, options?: RequestOptions): Promise<Wishlist> =>
      this.request<Wishlist>('POST', '/wishlists', {
        ...options,
        body: params,
      }),

    /**
     * Update a wishlist
     *
     * @example
     * ```ts
     * const wishlist = await client.wishlists.update(
     *   'wl_abc123',
     *   {
     *     name: 'Updated Name',
     *   },
     *   {
     *     token: '<token>',
     *   },
     * )
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/update-a-wishlist | API reference}
     */
    update: (
      id: string,
      params: UpdateWishlistParams,
      options?: RequestOptions,
    ): Promise<Wishlist> =>
      this.request<Wishlist>('PATCH', `/wishlists/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * Delete a wishlist
     *
     * @example
     * ```ts
     * await client.wishlists.delete('wl_abc123', {
     *   token: '<token>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/delete-a-wishlist | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/wishlists/${id}`, options),

    /**
     * Nested resource: Wishlist items
     */
    items: {
      /**
       * Add an item to a wishlist
       *
       * @example
       * ```ts
       * const item = await client.wishlists.items.create(
       *   'wl_abc123',
       *   {
       *     variant_id: 'variant_abc123',
       *     quantity: 1,
       *   },
       *   {
       *     token: '<token>',
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/add-item-to-wishlist | API reference}
       */
      create: (
        wishlistId: string,
        params: CreateWishlistItemParams,
        options?: RequestOptions,
      ): Promise<WishlistItem> =>
        this.request<WishlistItem>('POST', `/wishlists/${wishlistId}/items`, {
          ...options,
          body: params,
        }),

      /**
       * Update a wishlist item
       *
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/update-a-wishlist-item | API reference}
       */
      update: (
        wishlistId: string,
        itemId: string,
        params: UpdateWishlistItemParams,
        options?: RequestOptions,
      ): Promise<WishlistItem> =>
        this.request<WishlistItem>('PATCH', `/wishlists/${wishlistId}/items/${itemId}`, {
          ...options,
          body: params,
        }),

      /**
       * Remove an item from a wishlist
       *
       * @example
       * ```ts
       * await client.wishlists.items.delete('wl_abc123', 'wi_abc123', {
       *   token: '<token>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/store-api/wishlists/remove-item-from-wishlist | API reference}
       */
      delete: (wishlistId: string, itemId: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/wishlists/${wishlistId}/items/${itemId}`, options),
    },
  }
}
