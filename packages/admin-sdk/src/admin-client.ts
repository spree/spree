import type {
  AuthProvidersResponse,
  CodeInput,
  CountryCode,
  CurrencyCode,
  EmailPasswordLogin,
  FileUploadCreateParams,
  ListParams,
  LoginCredentials,
  PaginatedResponse,
  PaginationMeta,
  PreferenceSchema,
  ProviderLogin,
  RequestFn,
  RequestOptions,
  UploadFileOptions,
} from '@spree/sdk-core'
import { getParams, transformListParams, uploadFile } from '@spree/sdk-core'
import type {
  ActivityFilters,
  ActivitySort,
  AddressFilters,
  AddressSort,
  AdminUserFilters,
  AdminUserSort,
  AllowedOriginFilters,
  AllowedOriginSort,
  ApiKeyFilters,
  ApiKeySort,
  BusinessEntityFilters,
  BusinessEntitySort,
  CartFilters,
  CartSort,
  CatalogFilters,
  CatalogOrderMinimumFilters,
  CatalogOrderMinimumSort,
  CatalogSort,
  CategoryFilters,
  CategorySort,
  ChannelFilters,
  ChannelSort,
  ClaimFilters,
  ClaimReasonFilters,
  ClaimReasonSort,
  ClaimSort,
  CollectionFilters,
  CollectionSort,
  CommissionLineFilters,
  CommissionLineSort,
  CommissionRateFilters,
  CommissionRateSort,
  CompanyFilters,
  CompanyInvitationFilters,
  CompanyInvitationSort,
  CompanyMembershipFilters,
  CompanyMembershipSort,
  CompanyRoleFilters,
  CompanyRoleSort,
  CompanySort,
  ConsentRecordFilters,
  ConsentRecordSort,
  CouponCodeFilters,
  CouponCodeSort,
  CreditCardFilters,
  CreditCardSort,
  CustomerFilters,
  CustomerGroupFilters,
  CustomerGroupSort,
  CustomerSort,
  CustomFieldDefinitionFilters,
  CustomFieldDefinitionSort,
  CustomFieldFilters,
  CustomFieldSort,
  DataFeedFilters,
  DataFeedSort,
  DataRequestFilters,
  DataRequestSort,
  DeliveryMethodFilters,
  DeliveryMethodSort,
  DeliveryProfileFilters,
  DeliveryProfileSort,
  DeliveryZoneFilters,
  DeliveryZoneSort,
  DigitalAssetFilters,
  DigitalAssetSort,
  DigitalLinkFilters,
  DigitalLinkSort,
  DiscountFilters,
  DiscountSort,
  ExchangeFilters,
  ExchangeSort,
  ExportFilters,
  ExportSort,
  FeeFilters,
  FeeSort,
  FulfillmentFilters,
  FulfillmentSort,
  GiftCardBatchFilters,
  GiftCardBatchSort,
  GiftCardFilters,
  GiftCardSort,
  ImportFilters,
  ImportRowFilters,
  ImportRowSort,
  ImportSort,
  IntegrationFilters,
  IntegrationLogFilters,
  IntegrationLogSort,
  IntegrationSort,
  InvitationFilters,
  InvitationSort,
  InvoiceFilters,
  InvoiceRequestFilters,
  InvoiceRequestSort,
  InvoiceSort,
  LineItemFilters,
  LineItemSort,
  MarketFilters,
  MarketSort,
  MediaFilters,
  MediaSort,
  OptionTypeFilters,
  OptionTypeSort,
  OrderCancellationReasonFilters,
  OrderCancellationReasonSort,
  OrderChangeFilters,
  OrderChangeSort,
  OrderFilters,
  OrderGroupFilters,
  OrderGroupSort,
  OrderRoutingRuleFilters,
  OrderRoutingRuleSort,
  OrderSort,
  PackageTypeFilters,
  PackageTypeSort,
  PaymentFilters,
  PaymentMethodFilters,
  PaymentMethodRuleFilters,
  PaymentMethodRuleSort,
  PaymentMethodSort,
  PaymentSort,
  PaymentSourceFilters,
  PaymentSourceSort,
  PolicyFilters,
  PolicySort,
  PriceFilters,
  PriceListFilters,
  PriceListSort,
  PriceSort,
  ProductFilters,
  ProductSearchFilters,
  ProductSearchSort,
  ProductSort,
  ProductTypeFilters,
  ProductTypeSort,
  PromotionActionFilters,
  PromotionActionSort,
  PromotionFilters,
  PromotionRuleFilters,
  PromotionRuleSort,
  PromotionSort,
  PurchaseOrderFilters,
  PurchaseOrderSort,
  RefundFilters,
  RefundReasonFilters,
  RefundReasonSort,
  RefundSort,
  ReturnFilters,
  ReturnReasonFilters,
  ReturnReasonSort,
  ReturnSort,
  RoleFilters,
  RoleSort,
  SavedReportFilters,
  SavedReportSort,
  SellerFilters,
  SellerPayoutFilters,
  SellerPayoutSort,
  SellerRequirementFilters,
  SellerRequirementSort,
  SellerRequirementSubmissionFilters,
  SellerRequirementSubmissionSort,
  SellerSort,
  SellerTransferFilters,
  SellerTransferSort,
  StockLevelFilters,
  StockLevelSort,
  StockLocationFilters,
  StockLocationSort,
  StockMovementFilters,
  StockMovementSort,
  StockReservationFilters,
  StockReservationSort,
  StockTransferFilters,
  StockTransferSort,
  StoreCreditEventFilters,
  StoreCreditEventSort,
  StoreCreditFilters,
  StoreCreditSort,
  SupplierFilters,
  SupplierSort,
  TaxCategoryFilters,
  TaxCategorySort,
  TaxExemptionCertificateFilters,
  TaxExemptionCertificateSort,
  TaxExemptionReasonFilters,
  TaxExemptionReasonSort,
  TaxIdentifierFilters,
  TaxIdentifierSort,
  TaxLineFilters,
  TaxLineSort,
  TaxRateFilters,
  TaxRateSort,
  VariantFilters,
  VariantSort,
  WebhookDeliveryFilters,
  WebhookDeliverySort,
  WebhookEndpointFilters,
  WebhookEndpointSort,
} from './types/filters.generated'

// ============================================
// Semantic reporting contract (docs/plans/6.0-analytics-semantic-layer.md)
// ============================================

// Every sales context field, so adding one to `VariantSalesContextParams`
// fails to compile until it is listed here too.
const VARIANT_SALES_CONTEXT_FIELDS: Record<keyof VariantSalesContextParams, true> = {
  order_id: true,
  market_id: true,
  channel_id: true,
  customer_id: true,
  company_id: true,
  currency: true,
}

// The sales context scopes and prices the list, so it stays out of the Ransack filters.
function variantListQuery(
  params: ListParams<VariantFilters, VariantSort> & VariantSalesContextParams,
): ReturnType<typeof transformListParams> {
  const filters: Record<string, unknown> = { ...params }
  const context: Record<string, string> = {}
  for (const field of Object.keys(VARIANT_SALES_CONTEXT_FIELDS)) {
    const value = filters[field]
    if (typeof value === 'string' && value) context[field] = value
    delete filters[field]
  }
  return { ...transformListParams(filters), ...context }
}

export type ReportingGrain = 'hour' | 'day' | 'week' | 'month'

export type ReportingCompare = 'previous_period' | 'previous_year'

export type ReportingMetricFilterOp = 'eq' | 'gt' | 'gte' | 'lt' | 'lte'

export type ReportingQuery = {
  /** Registered metric names — discover via `reporting.schema()`. */
  metrics: string[]
  dimensions?: Array<
    | string
    | {
        name: string
        grain?: ReportingGrain
        /**
         * Include members with no matching rows, so a breakdown lists what had
         * no activity ("which products never sold"). One dimension only, and
         * only where `supports_include_empty` is set on the schema entry.
         */
        include_empty?: boolean
      }
  >
  filters?: Array<{ dimension: string; op: 'eq' | 'in'; value: string | string[] }>
  /**
   * Filter on an aggregate (a HAVING clause), e.g. `units_sold = 0`. Narrows
   * the rows only — the totals stay the period's real figure. The metric must
   * also appear in `metrics`, and cannot be a derived one.
   */
  metric_filters?: Array<{ metric: string; op: ReportingMetricFilterOp; value: number }>
  /**
   * A named preset (`last_month`, `week_to_date`, `last_4_weeks`, any
   * `last_<n>_<days|weeks|months>`), or ISO 8601 dates/datetimes in
   * since/until (a bare date covers the store's whole day); defaults to the
   * last 30 days. Everything resolves in the store timezone.
   */
  time_range?: { preset?: string; since?: string; until?: string }
  compare?: ReportingCompare
  /** Metric name, `-` prefix for descending. */
  sort?: string
  limit?: number
  currency?: CodeInput<CurrencyCode>
}

export interface ReportingSchemaMetric {
  name: string
  /** Metrics from different families cannot be combined in one query. */
  family?: string
  label: string
  description?: string
  format: 'money' | 'integer' | 'decimal' | 'percent' | string
  currency?: CurrencyCode
  derived: boolean
  /** Derived metrics are computed after aggregation, so they cannot be sorted or filtered in SQL. */
  filterable?: boolean
}

export interface ReportingSchemaDimension {
  name: string
  label: string
  description?: string
  type: 'value' | 'time' | string
  grains?: ReportingGrain[]
  /** Set when rows carry hydrated `{ id, label, meta }` payloads for this dimension. */
  lookup?: string
  filter_ops: Array<'eq' | 'in'>
  /** Whether this dimension can lead a query with `include_empty`. */
  supports_include_empty?: boolean
  /** Enumerated raw values for status-like dimensions. */
  values?: Array<{ name: string; label: string }>
  /** Metrics this dimension can break down without double counting. */
  compatible_metrics: string[]
}

/** Members that can be queried together: sales, payments, inventory, carts. */
export interface ReportingSchemaFamily {
  name: string
  label: string
  metrics: string[]
  dimensions: string[]
}

/** The self-describing contract, filtered to what the caller may reference. */
export interface ReportingSchema {
  meta: { currency: CurrencyCode; timezone: string; supported_currencies: CurrencyCode[] }
  families: ReportingSchemaFamily[]
  metrics: ReportingSchemaMetric[]
  dimensions: ReportingSchemaDimension[]
  time_range: {
    presets: Array<{ name: string; label: string }>
    relative: string[]
    absolute: string
  }
  /** Ranking defaults the server applies (`limit` when omitted, and its ceiling). */
  limits: { default: number; max: number; max_buckets?: number }
  /** Ops accepted by `metric_filters`. */
  metric_filter_ops?: ReportingMetricFilterOp[]
  compare_modes?: ReportingCompare[]
}

export interface DashboardCounters {
  /** Prefixed channel id the order-based counts are scoped to; null means all channels. Stock counts are always store-wide. */
  channel_id: string | null
  /**
   * The counters registered on `Spree.reporting` that this caller may read,
   * in registration order. Labels, links and the sidebar entry each one
   * badges all come from the server, so a counter an extension registers
   * renders without a dashboard change.
   */
  counters: DashboardCounter[]
}

export interface AuthTokens {
  /** Short-lived JWT access token. Goes in `Authorization: Bearer`. Keep in memory only. */
  token: string
  user: AdminUser
}

export interface PermissionRule {
  /** true for `can`, false for `cannot` */
  allow: boolean
  /** Action names, e.g. ["read", "update"] or ["manage"] */
  actions: string[]
  /** Subject short names, e.g. ["product"] or ["all"] */
  subjects: string[]
  /** Whether the server rule has per-record conditions. If true, the action may be denied at the record level and the SPA should expect possible 403. */
  has_conditions: boolean
}

export interface MeResponse {
  /**
   * The signed-in admin, serialized exactly like every other admin user — so a
   * profile save can be merged straight into the auth context without dropping
   * the fields the top bar reads (`full_name`, `avatar_url`).
   */
  user: AdminUser
  permissions: PermissionRule[]
  /**
   * The flat expanded catalog permission keys the user holds on the current
   * store (`read_orders`, `write_products`, …) — the same vocabulary as API
   * key scopes and the role editor. `write_x` is always accompanied by its
   * implied `read_x`.
   */
  permission_keys: string[]
}

import type {
  ActivityCreateParams,
  ActivityUpdateParams,
  AdminUserUpdateParams,
  AllowedOriginCreateParams,
  AllowedOriginUpdateParams,
  ApiKeyCreateParams,
  ApiKeyUpdateParams,
  BulkTagsParams,
  BusinessEntityCreateParams,
  BusinessEntityUpdateParams,
  CatalogAssignParams,
  CatalogCreateParams,
  CatalogOrderMinimumParams,
  CatalogProductTermsParams,
  CatalogUpdateParams,
  CategoryCreateParams,
  CategoryPublicationCreateParams,
  CategoryPublicationUpdateParams,
  CategoryRepositionParams,
  CategoryUpdateParams,
  ChannelAddCategoriesParams,
  ChannelAddCollectionsParams,
  ChannelAddProductsParams,
  ChannelCreateParams,
  ChannelRemoveCategoriesParams,
  ChannelRemoveCollectionsParams,
  ChannelRemoveProductsParams,
  ChannelUpdateParams,
  ClaimCancelParams,
  ClaimCreateParams,
  ClaimDenyParams,
  ClaimResolveParams,
  ClaimUpdateParams,
  CollectionCreateParams,
  CollectionExclusionCreateParams,
  CollectionPublicationCreateParams,
  CollectionPublicationUpdateParams,
  CollectionUpdateParams,
  CommissionRateCreateParams,
  CommissionRateUpdateParams,
  CommissionRuleType,
  CompanyAddressCreateParams,
  CompanyAddressUpdateParams,
  CompanyCreateParams,
  CompanyMembershipCreateParams,
  CompanyUpdateParams,
  CustomerAddressCreateParams,
  CustomerAddressUpdateParams,
  CustomerBulkGroupsParams,
  CustomerCreateParams,
  CustomerGroupCreateParams,
  CustomerGroupUpdateParams,
  CustomerStoreCreditCreateParams,
  CustomerStoreCreditUpdateParams,
  CustomerUpdateParams,
  CustomFieldCreateParams,
  CustomFieldDefinitionCreateParams,
  CustomFieldDefinitionUpdateParams,
  CustomFieldOwnerType,
  CustomFieldResourceType,
  CustomFieldUpdateParams,
  DataFeedCreateParams,
  DataFeedUpdateParams,
  DataRequestCreateParams,
  DeliveryCreateParams,
  DeliveryMarkDeliveredParams,
  DeliveryMethodCreateParams,
  DeliveryMethodRuleCreateParams,
  DeliveryMethodRuleUpdateParams,
  DeliveryMethodUpdateParams,
  DeliveryOriginGroupParams,
  DeliveryProfileCreateParams,
  DeliveryProfileUpdateParams,
  DeliveryUpdateParams,
  DeliveryZoneCreateParams,
  DeliveryZoneUpdateParams,
  DigitalAssetCreateParams,
  DigitalAssetProvider,
  DigitalAssetUpdateParams,
  DiscountCodeApplyParams,
  DiscountCreateParams,
  DiscountUpdateParams,
  EmailTemplateDraftParams,
  EmailTemplateLanguageParams,
  EmailTemplatePreviewParams,
  EmailTemplateRestoreParams,
  EmailTemplateVersionParams,
  ExchangeCancelParams,
  ExchangeCreateParams,
  ExchangeFulfillParams,
  ExchangeReceiveParams,
  ExchangeUpdateParams,
  ExportCreateParams,
  FeeCreateParams,
  FeeUpdateParams,
  FulfillmentCreateParams,
  FulfillmentFulfillParams,
  FulfillmentMarkDeliveredParams,
  FulfillmentSplitParams,
  FulfillmentUpdateParams,
  GiftCardApplyParams,
  GiftCardBatchCreateParams,
  GiftCardCreateParams,
  GiftCardUpdateParams,
  ImportCompleteMappingParams,
  ImportCreateParams,
  IntegrationCreateParams,
  IntegrationUpdateParams,
  InvitationAcceptParams,
  InvitationCreateParams,
  InvoiceCreateParams,
  InvoiceGenerateParams,
  InvoiceUpdateParams,
  LineItemCreateParams,
  LineItemUpdateParams,
  MaintenanceTaskRunCreateParams,
  MarketCreateParams,
  MarketUpdateParams,
  MediaCreateParams,
  MediaLibraryCreateParams,
  MediaLibraryUpdateParams,
  MediaUpdateParams,
  MediaUsageReference,
  MeUpdateParams,
  OauthAuthorizationParams,
  OptionTypeCreateParams,
  OptionTypeUpdateParams,
  OptionValueCreateParams,
  OrderCancelParams,
  OrderChangeCreateParams,
  OrderChangePreviewParams,
  OrderCompleteParams,
  OrderCreateParams,
  OrderDocumentCreateParams,
  OrderDocumentUpdateParams,
  OrderRoutingRuleCreateParams,
  OrderRoutingRuleUpdateParams,
  OrderUpdateParams,
  PackageTypeCreateParams,
  PackageTypeUpdateParams,
  PasswordResetParams,
  PasswordResetRequestParams,
  PaymentCaptureParams,
  PaymentCreateParams,
  PaymentMethodCreateParams,
  PaymentMethodRuleCreateParams,
  PaymentMethodRuleUpdateParams,
  PaymentMethodUpdateParams,
  PolicyCreateParams,
  PolicyUpdateParams,
  PriceBulkDestroyParams,
  PriceBulkUpsertParams,
  PriceCreateParams,
  PriceListCreateParams,
  PriceListUpdateParams,
  PriceUpdateParams,
  ProductBulkCategoriesParams,
  ProductBulkChannelsParams,
  ProductBulkCollectionsParams,
  ProductBulkDestroyParams,
  ProductBulkStatusParams,
  ProductCreateParams,
  ProductMembershipRepositionParams,
  ProductPublicationCreateParams,
  ProductPublicationUpdateParams,
  ProductRejectParams,
  ProductTypeApplyToProductsResponse,
  ProductTypeCreateParams,
  ProductTypeUpdateParams,
  ProductUpdateParams,
  PromotionActionCalculator,
  PromotionActionCreateParams,
  PromotionActionUpdateParams,
  PromotionCreateParams,
  PromotionRuleCreateParams,
  PromotionRuleUpdateParams,
  PromotionUpdateParams,
  PurchaseOrderCancelParams,
  PurchaseOrderCreateParams,
  PurchaseOrderUpdateParams,
  ReasonCreateParams,
  ReasonUpdateParams,
  ReceivableCloseParams,
  RefundCreateParams,
  ReturnCancelParams,
  ReturnCreateParams,
  ReturnReceiveParams,
  ReturnRefundParams,
  ReturnUpdateParams,
  RoleCreateParams,
  RoleUpdateParams,
  SavedReportCreateParams,
  SavedReportUpdateParams,
  SellerApproveParams,
  SellerBalancesResponse,
  SellerCreateParams,
  SellerInvitationCreateParams,
  SellerInviteParams,
  SellerOnboarding,
  SellerPayoutCompleteParams,
  SellerRejectParams,
  SellerReopenOnboardingParams,
  SellerRequirementCreateParams,
  SellerRequirementReviewParams,
  SellerRequirementType,
  SellerRequirementUpdateParams,
  SellerRequirementWaiveParams,
  SellerRoleCreateParams,
  SellerRoleUpdateParams,
  SellerSettleParams,
  SellerSuspendParams,
  SellerTeamMemberUpdateParams,
  SellerUpdateParams,
  SetupCountries,
  SetupParams,
  ShippingLabelCreateParams,
  StockLevelBulkUpsertParams,
  StockLevelUpdateParams,
  StockLocationCreateParams,
  StockLocationUpdateParams,
  StockReceiptCreateParams,
  StockTransferCancelParams,
  StockTransferCreateParams,
  StockTransferMarkInTransitParams,
  StockTransferUpdateParams,
  StoreCreditApplyParams,
  StoreCreditListResponse,
  StoreDataSources,
  StorePayoutProvider,
  StoreUpdateParams,
  SupplierCreateParams,
  SupplierUpdateParams,
  TaxCategoryCreateParams,
  TaxCategoryUpdateParams,
  TaxCodeOption,
  TaxExemptionCertificateCreateParams,
  TaxExemptionCertificateUpdateParams,
  TaxExemptionReasonCreateParams,
  TaxExemptionReasonUpdateParams,
  TaxIdentifierCreateParams,
  TaxIdentifierUpdateParams,
  TaxProviderOption,
  TaxRateCreateParams,
  TaxRateUpdateParams,
  TrackingCarrierOption,
  UpdateCompanyMembershipParams,
  VariantCreateParams,
  VariantSalesContextParams,
  VariantUpdateParams,
  WebhookEndpointCreateParams,
  WebhookEndpointDisableParams,
  WebhookEndpointUpdateParams,
} from './params'
import type {
  Activity,
  Address,
  AdminUser,
  AgentPaymentTestResult,
  AllowedOrigin,
  ApiKey,
  BulkProductResult,
  BulkPublicationResult,
  BusinessEntity,
  CalculatorType,
  Cart,
  CartSummary,
  Catalog,
  CatalogAssignment,
  CatalogOrderMinimum,
  CatalogProduct,
  Category,
  CategoryPublication,
  Channel,
  Claim,
  ClaimReason,
  Collection,
  CollectionExclusion,
  CollectionProduct,
  CollectionPublication,
  CollectionRuleTypeDefinition,
  CommissionLine,
  CommissionRate,
  Company,
  CompanyInvitation,
  CompanyMembership,
  CompanyRole,
  ConsentRecord,
  Country,
  CouponCode,
  CreditCard,
  Customer,
  CustomerGroup,
  CustomField,
  CustomFieldDefinition,
  DashboardCounter,
  DataFeed,
  DataFeedType,
  DataRequest,
  Delivery,
  DeliveryMethod,
  DeliveryMethodRule,
  DeliveryOriginGroup,
  DeliveryProfile,
  DeliveryRateProviderOption,
  DeliveryZone,
  Diagnostics,
  DigitalAsset,
  DigitalLink,
  Discount,
  EmailTemplate,
  EmailTemplatePreview,
  EmailTemplateRevision,
  EmailTemplateSampleRecord,
  Exchange,
  Export,
  Fee,
  FileUpload,
  Fulfillment,
  FulfillmentProviderOption,
  GiftCard,
  GiftCardBatch,
  Import,
  ImportRow,
  Integration,
  IntegrationConnectionResult,
  IntegrationLog,
  IntegrationTypeDefinition,
  Invitation,
  InvitationAcceptanceLink,
  Invoice,
  InvoiceRequest,
  LineItem,
  Locale,
  MaintenanceTaskRun,
  Market,
  Media,
  OauthAccessToken,
  OauthApplication,
  OauthConsentRequest,
  OauthRedirect,
  OptionType,
  OptionValue,
  Order,
  OrderCancellationReason,
  OrderChange,
  OrderChangePreview,
  OrderDocument,
  OrderGroup,
  OrderRoutingRule,
  PackageType,
  Payment,
  PaymentMethod,
  PaymentMethodRule,
  PaymentMethodType,
  PaymentSource,
  Permission,
  Policy,
  Price,
  PriceList,
  PriceListProduct,
  Product,
  ProductMembershipResult,
  ProductPublication,
  ProductType,
  Promotion,
  PromotionAction,
  PromotionRule,
  PurchaseOrder,
  Refund,
  RefundReason,
  ReportingResult,
  ResourceTranslations,
  ResourceTranslationsNode,
  ResourceTypeDefinition,
  Return,
  ReturnReason,
  Role,
  SavedReport,
  Seller,
  SellerPayout,
  SellerRequirement,
  SellerRequirementSubmission,
  SellerRole,
  SellerRoleUnlinkedSeller,
  SellerTeamMember,
  SellerTransfer,
  SetupStatus,
  ShippingLabel,
  StockLevel,
  StockLocation,
  StockMovement,
  StockReceipt,
  StockReservation,
  StockTransfer,
  Store,
  StoreCredit,
  StoreCreditEvent,
  Supplier,
  Tag,
  TaxCategory,
  TaxExemptionCertificate,
  TaxExemptionReason,
  TaxIdentifier,
  TaxLine,
  TaxRate,
  TranslatableResource,
  TranslationBatchEntry,
  TranslationCoverage,
  UpdateStatus,
  UpgradeStep,
  UpgradeStepsMeta,
  Variant,
  WebhookDelivery,
  WebhookEndpoint,
  WebhookEvent,
} from './types'

/**
 * Maps a built-in CustomField owner type (e.g. `product`) to its admin
 * route segment. The generic `client.customFields(ownerType, ownerId)` escape
 * hatch reads this map; plugin owners that aren't registered here hit the
 * runtime "Unknown owner type" error and should use the first-class accessor
 * exposed by their plugin.
 *
 * This is the one list of built-in owners: `CustomFieldOwnerType` in
 * `params.ts` is its keys.
 */
export const CUSTOM_FIELD_OWNER_PATHS = {
  product: '/products',
  variant: '/variants',
  order: '/orders',
  customer: '/customers',
  category: '/categories',
  collection: '/collections',
  option_type: '/option_types',
  seller: '/sellers',
  promotion: '/promotions',
  gift_card: '/gift_cards',
  store_credit: '/store_credits',
  stock_transfer: '/stock_transfers',
  purchase_order: '/purchase_orders',
  company: '/companies',
  payment_method: '/payment_methods',
  delivery_method: '/delivery_methods',
  tax_rate: '/tax_rates',
  product_type: '/product_types',
  media: '/media',
  store: '/stores',
  return: '/returns',
  exchange: '/exchanges',
  claim: '/claims',
  fulfillment: '/fulfillments',
  option_value: '/option_values',
  supplier: '/suppliers',
} as const

// `pnpm docs:examples` writes the `@example` and `@see` tags on the methods
// below from examples/ and the API reference. Edit those, not the tags.
/** Which permission catalog to list: staff roles' (the default) or seller roles'. */
export type PermissionListParams = {
  audience?: 'store' | 'seller'
}

export class AdminClient {
  /**
   * Low-level request function for calling custom Admin API endpoints —
   * e.g. ones added by a Spree extension gem that doesn't ship its own
   * client.
   *
   * Uses the same auth headers (secret API key or JWT, whichever was
   * configured), retry logic, and base URL as the built-in resources.
   * Paths are relative to `/api/v3/admin`.
   *
   * @example
   * ```ts
   * import { createAdminClient } from '@spree/admin-sdk'
   * import type { PaginatedResponse } from '@spree/admin-sdk'
   *
   * interface Brand { id: string; name: string; slug: string }
   *
   * const client = createAdminClient({ baseUrl: 'https://api.shop.com', token: '...' })
   *
   * const brands = await client.request<PaginatedResponse<Brand>>('GET', '/brands')
   * const brand = await client.request<Brand>('GET', '/brands/brand_2X9aQf7kEw')
   * ```
   */
  readonly request: RequestFn

  constructor(request: RequestFn) {
    this.request = request
  }

  /**
   * Builds a `customFields` accessor whose methods expect the parent ID as
   * their first argument. Inlined by each first-class resource (`products`,
   * `orders`, …) so callers can write `client.products.customFields.list(id)`.
   * The generic `customFields(ownerType, ownerId)` escape hatch curries the
   * parent ID up front and returns the same shape minus the leading `parentId`.
   * @internal
   */
  private parentScopedCustomFields(basePath: string) {
    return {
      list: (
        parentId: string,
        params?: ListParams<CustomFieldFilters, CustomFieldSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CustomField>> =>
        this.request<PaginatedResponse<CustomField>>(
          'GET',
          `${basePath}/${parentId}/custom_fields`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (parentId: string, id: string, options?: RequestOptions): Promise<CustomField> =>
        this.request<CustomField>('GET', `${basePath}/${parentId}/custom_fields/${id}`, options),

      create: (
        parentId: string,
        params: CustomFieldCreateParams,
        options?: RequestOptions,
      ): Promise<CustomField> =>
        this.request<CustomField>('POST', `${basePath}/${parentId}/custom_fields`, {
          ...options,
          body: params,
        }),

      update: (
        parentId: string,
        id: string,
        params: CustomFieldUpdateParams,
        options?: RequestOptions,
      ): Promise<CustomField> =>
        this.request<CustomField>('PATCH', `${basePath}/${parentId}/custom_fields/${id}`, {
          ...options,
          body: params,
        }),

      delete: (parentId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `${basePath}/${parentId}/custom_fields/${id}`, options),
    }
  }

  /**
   * Builds a read-only `translations` accessor for a translatable parent
   * resource. `get` returns the full matrix (source values + per-locale
   * translations + nested translatable children). Writes go through
   * `client.translations.batch(...)`, the single atomic write surface.
   * @internal
   */
  private parentScopedTranslations(basePath: string) {
    return {
      get: (parentId: string, options?: RequestOptions): Promise<ResourceTranslations> =>
        this.request<{ data: ResourceTranslations }>(
          'GET',
          `${basePath}/${parentId}/translations`,
          options,
        ).then((r) => r.data),
    }
  }

  /**
   * The uniform nested products surface every product-curating parent
   * exposes — categories, collections, catalogs and price lists all speak
   * the same protocol. Both writes are bulk: one request adds or removes
   * any number of products, and the counts report what actually changed
   * (already-present ids don't fail an add, non-members don't fail a
   * remove).
   */
  private productMembership<Row = Product>(basePath: string) {
    return {
      /**
       * A parent whose listing says more about a member than the plain
       * product does — a catalog reports what its agreement charges — types
       * `Row` accordingly.
       */
      list: (
        parentId: string,
        params?: ListParams<ProductFilters, ProductSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Row>> =>
        this.request<PaginatedResponse<Row>>('GET', `${basePath}/${parentId}/products`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /** Bulk-adds products; already-present rows are skipped. */
      create: (
        parentId: string,
        productIds: string[],
        options?: RequestOptions,
      ): Promise<ProductMembershipResult> =>
        this.request<ProductMembershipResult>('POST', `${basePath}/${parentId}/products`, {
          ...options,
          body: { product_ids: productIds },
        }),

      /** Bulk-removes products; ids that aren't members are ignored. */
      delete: (
        parentId: string,
        productIds: string[],
        options?: RequestOptions,
      ): Promise<ProductMembershipResult> =>
        this.request<ProductMembershipResult>('DELETE', `${basePath}/${parentId}/products`, {
          ...options,
          body: { product_ids: productIds },
        }),
    }
  }

  /**
   * `productMembership` plus per-member reposition, for the parents whose
   * membership carries a manual order (categories, collections).
   */
  /**
   * The channels a product, category or collection is published on, nested under it,
   * each with an optional `published_at` / `unpublished_at` window.
   */
  private channelPublications<Publication, CreateParams, UpdateParams>(basePath: string) {
    return {
      list: (
        parentId: string,
        params?: ListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Publication>> =>
        this.request<PaginatedResponse<Publication>>(
          'GET',
          `${basePath}/${parentId}/publications`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),

      create: (
        parentId: string,
        params: CreateParams,
        options?: RequestOptions,
      ): Promise<Publication> =>
        this.request<Publication>('POST', `${basePath}/${parentId}/publications`, {
          ...options,
          body: params,
        }),

      update: (
        parentId: string,
        id: string,
        params: UpdateParams,
        options?: RequestOptions,
      ): Promise<Publication> =>
        this.request<Publication>('PATCH', `${basePath}/${parentId}/publications/${id}`, {
          ...options,
          body: params,
        }),

      delete: (parentId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `${basePath}/${parentId}/publications/${id}`, options),
    }
  }

  private positionedProductMembership<Row = Product>(basePath: string) {
    return {
      ...this.productMembership<Row>(basePath),

      /** Persists a drag-to-reorder; `new_position` is a 0-based index. */
      reposition: (
        parentId: string,
        productId: string,
        params: ProductMembershipRepositionParams,
        options?: RequestOptions,
      ): Promise<void> =>
        this.request<void>('PATCH', `${basePath}/${parentId}/products/${productId}/reposition`, {
          ...options,
          body: params,
        }),
    }
  }

  /**
   * Generic accessor for any custom-field-bearing resource. Use the
   * first-class accessors (`client.products.customFields`, etc.) when
   * available — they're more discoverable. Use this when the owner is a
   * plugin-registered resource without a dedicated accessor.
   *
   * ```ts
   * await client.customFields('product', 'prod_xxx').list()
   * ```
   */
  customFields(ownerType: CustomFieldOwnerType, ownerId: string) {
    const ownerPath = (CUSTOM_FIELD_OWNER_PATHS as Record<string, string>)[ownerType]
    if (!ownerPath) {
      throw new Error(
        `Unknown custom-field owner type: ${ownerType}. Add it to CUSTOM_FIELD_OWNER_PATHS.`,
      )
    }
    const scoped = this.parentScopedCustomFields(ownerPath)
    return {
      list: (params?: ListParams<CustomFieldFilters, CustomFieldSort>, options?: RequestOptions) =>
        scoped.list(ownerId, params, options),
      get: (id: string, options?: RequestOptions) => scoped.get(ownerId, id, options),
      create: (params: CustomFieldCreateParams, options?: RequestOptions) =>
        scoped.create(ownerId, params, options),
      update: (id: string, params: CustomFieldUpdateParams, options?: RequestOptions) =>
        scoped.update(ownerId, id, params, options),
      delete: (id: string, options?: RequestOptions) => scoped.delete(ownerId, id, options),
    }
  }

  // ============================================
  // Custom Field Definitions (per resource type)
  // ============================================

  readonly customFieldDefinitions = {
    /**
     * @example
     * ```ts
     * const { data: definitions } = await client.customFieldDefinitions.list({
     *   resource_type_eq: 'product',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/custom-fields/list-custom-field-definitions | API reference}
     */
    list: (
      params?: ListParams<CustomFieldDefinitionFilters, CustomFieldDefinitionSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<CustomFieldDefinition>> =>
      this.request<PaginatedResponse<CustomFieldDefinition>>('GET', '/custom_field_definitions', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const definition = await client.customFieldDefinitions.get('cfd_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/custom-fields/show-a-custom-field-definition | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<CustomFieldDefinition> =>
      this.request<CustomFieldDefinition>('GET', `/custom_field_definitions/${id}`, options),

    /**
     * What a definition can be attached to. Comes from the server's registry,
     * so a resource an extension adds is offered without a dashboard release.
     *
     * @example
     * ```ts
     * // What a definition can be attached to. Comes from the server's registry, so
     * // a resource an extension adds shows up here without a client release.
     * const { data: resourceTypes } = await client.customFieldDefinitions.resourceTypes()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/custom-field-definitions/list-what-custom-fields-can-be-attached-to | API reference}
     */
    resourceTypes: (options?: RequestOptions): Promise<{ data: CustomFieldResourceType[] }> =>
      this.request<{ data: CustomFieldResourceType[] }>(
        'GET',
        '/custom_field_definitions/resource_types',
        options,
      ),

    /**
     * @example
     * ```ts
     * const definition = await client.customFieldDefinitions.create({
     *   namespace: 'specs',
     *   key: 'origin',
     *   label: 'Country of Origin',
     *   field_type: 'short_text',
     *   resource_type: 'product',
     *   storefront_visible: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/custom-fields/create-a-custom-field-definition | API reference}
     */
    create: (
      params: CustomFieldDefinitionCreateParams,
      options?: RequestOptions,
    ): Promise<CustomFieldDefinition> =>
      this.request<CustomFieldDefinition>('POST', '/custom_field_definitions', {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * const definition = await client.customFieldDefinitions.update('cfd_UkLWZg9DAJ', {
     *   label: 'Country of Origin',
     *   storefront_visible: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/custom-fields/update-a-custom-field-definition | API reference}
     */
    update: (
      id: string,
      params: CustomFieldDefinitionUpdateParams,
      options?: RequestOptions,
    ): Promise<CustomFieldDefinition> =>
      this.request<CustomFieldDefinition>('PATCH', `/custom_field_definitions/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.customFieldDefinitions.delete('cfd_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/custom-fields/delete-a-custom-field-definition | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/custom_field_definitions/${id}`, options),

    translations: this.parentScopedTranslations('/custom_field_definitions'),
  }

  // ============================================
  // Authentication
  // ============================================

  readonly auth = {
    /**
     * Exchange credentials for an access token. The refresh token is delivered as an
     * HttpOnly cookie scoped to `/api/v3/admin/auth` — never returned in the response body.
     *
     * @example
     * ```ts
     * // The refresh token is set as an HttpOnly cookie; only `token` and `user` come back in the body.
     * const auth = await client.auth.login({
     *   email: 'admin@example.com',
     *   password: 'password123',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/login | API reference}
     */
    login: (credentials: LoginCredentials, options?: RequestOptions): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', '/auth/login', { ...options, body: credentials }),

    /**
     * Rotate the refresh cookie and obtain a new access token. Driven entirely by the
     * `spree_admin_refresh_token` HttpOnly cookie + `X-CSRF-Token` header (set by the SDK).
     *
     * @example
     * ```ts
     * // Driven entirely by the HttpOnly refresh-token cookie + CSRF header (set by the SDK).
     * const auth = await client.auth.refresh()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/refresh-token | API reference}
     */
    refresh: (options?: RequestOptions): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', '/auth/refresh', options),

    /**
     * Revoke the current refresh token server-side and clear auth cookies.
     * Idempotent: succeeds even when no session exists.
     *
     * @example
     * ```ts
     * await client.auth.logout()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/logout | API reference}
     */
    logout: (options?: RequestOptions): Promise<void> =>
      this.request<void>('POST', '/auth/logout', options),

    /**
     * List the authentication providers this store accepts. Unauthenticated — it
     * is read before a session exists, to decide whether the login page shows the
     * password form, SSO buttons, or both.
     */
    providers: (options?: RequestOptions): Promise<AuthProvidersResponse> =>
      this.request<AuthProvidersResponse>('GET', '/auth/providers', options),

    /**
     * Public (unauthenticated) lookup of a pending invitation by prefixed ID + token.
     * Returns just the safe-to-render context (store, role, inviter, invitee_exists)
     * so the SPA acceptance page can decide between sign-in and signup forms.
     */
    lookupInvitation: (id: string, token: string, options?: RequestOptions): Promise<Invitation> =>
      this.request<Invitation>('GET', `/auth/invitations/${id}/lookup`, {
        ...options,
        params: { token },
      }),

    /**
     * Public (unauthenticated) accept of an invitation. For existing accounts the
     * caller passes their password; for new accounts they pass password +
     * confirmation + names. Either path issues a JWT + refresh-token cookie
     * identical to `login`.
     *
     * @example
     * ```ts
     * // The invitation ID and token come from the link in the invitation email.
     * // An invitee without an account sets a password here; one with an account
     * // signs in with theirs. The refresh token is set as an HttpOnly cookie.
     * const auth = await client.auth.acceptInvitation('inv_UkLWZg9DAJ', 'xK3pQ9vLmT2wRz8N', {
     *   password: 'password123',
     *   password_confirmation: 'password123',
     *   first_name: 'Robin',
     *   last_name: 'Ellis',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/accept-an-invitation | API reference}
     */
    acceptInvitation: (
      id: string,
      token: string,
      params: InvitationAcceptParams,
      options?: RequestOptions,
    ): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', `/auth/invitations/${id}/accept`, {
        ...options,
        params: { token },
        body: params,
      }),

    /**
     * Public (unauthenticated) first-run setup availability check. True only
     * while the installation has no admin user — the login page uses it to
     * offer the setup screen.
     *
     * @example
     * ```ts
     * // True only until the installation has its first admin user.
     * const { setup_required } = await client.auth.setupStatus()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/check-first-run-setup-availability | API reference}
     */
    setupStatus: (options?: RequestOptions): Promise<SetupStatus> =>
      this.request<SetupStatus>('GET', '/auth/setup', options),

    /**
     * Public (unauthenticated) list of countries the store can be set up in,
     * each with the currency and official languages derived from it. Returns
     * 404 once any admin user exists.
     *
     * @example
     * ```ts
     * // Each country comes with the currency and languages the store would start with.
     * const { countries } = await client.auth.setupCountries()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/list-countries-for-first-run-setup | API reference}
     */
    setupCountries: (options?: RequestOptions): Promise<SetupCountries> =>
      this.request<SetupCountries>('GET', '/auth/setup/countries', options),

    /**
     * Public (unauthenticated) first-run setup: creates the first admin
     * account and names the store, authorized by the one-time setup token
     * printed at install time. Issues a JWT + refresh-token cookie identical
     * to `login`. Returns 404 once any admin user exists.
     *
     * @example
     * ```ts
     * // The setup token is printed when Spree is installed. The refresh token is
     * // set as an HttpOnly cookie; only `token` and `user` come back in the body.
     * const auth = await client.auth.completeSetup({
     *   setup_token: 'st_9f2c4e7a1b8d',
     *   email: 'owner@example.com',
     *   password: 'Secret123!',
     *   password_confirmation: 'Secret123!',
     *   first_name: 'Olivia',
     *   last_name: 'Owner',
     *   store_name: 'My Store',
     *   country_code: 'US',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/complete-first-run-setup | API reference}
     */
    completeSetup: (params: SetupParams, options?: RequestOptions): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', '/auth/setup', { ...options, body: params }),

    /**
     * Public (unauthenticated) request for a password reset email. Always
     * resolves (202) whether or not the email matches an account, to prevent
     * enumeration. The emailed link points at `redirect_url` when it is on the
     * dashboard's origin and the account is staff of the store, otherwise at the
     * dashboard's reset page, with the reset token appended as `?token=`.
     *
     * @example
     * ```ts
     * // Always resolves (202) whether or not the email exists — no account enumeration.
     * // The emailed link points at redirect_url with the reset token appended as ?token=.
     * await client.auth.requestPasswordReset({
     *   email: 'admin@example.com',
     *   redirect_url: 'https://admin.your-store.com/reset-password',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/request-password-reset | API reference}
     */
    requestPasswordReset: (
      params: PasswordResetRequestParams,
      options?: RequestOptions,
    ): Promise<void> =>
      this.request<void>('POST', '/auth/password_resets', { ...options, body: params }),

    /**
     * Public (unauthenticated) consume of a password reset token: sets the new
     * password and signs the admin in (JWT + refresh-token cookie, like `login`).
     * The token is single-use — it invalidates as soon as the password changes.
     *
     * @example
     * ```ts
     * // The token comes from the emailed link's ?token= param. On success the admin
     * // is signed in: a JWT comes back and the refresh token is set as an HttpOnly cookie.
     * const auth = await client.auth.resetPassword('reset-token-from-email', {
     *   password: 'new-password-123',
     *   password_confirmation: 'new-password-123',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/reset-password | API reference}
     */
    resetPassword: (
      token: string,
      params: PasswordResetParams,
      options?: RequestOptions,
    ): Promise<AuthTokens> =>
      this.request<AuthTokens>('PATCH', `/auth/password_resets/${encodeURIComponent(token)}`, {
        ...options,
        body: params,
      }),
  }

  // ============================================
  // Current admin user + permissions
  // ============================================

  readonly me = {
    /**
     * Get the current admin user profile and their serialized permissions.
     *
     * @example
     * ```ts
     * const me = await client.me.get()
     * if (
     *   me.permissions.some(
     *     (r) => r.allow && r.actions.includes('manage') && r.subjects.includes('product'),
     *   )
     * ) {
     *   // show "Create product" button
     * }
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/get-current-admin-user-and-permissions | API reference}
     */
    get: (options?: RequestOptions): Promise<MeResponse> =>
      this.request<MeResponse>('GET', '/me', options),

    /**
     * Update the current admin's own profile (e.g. their UI language).
     *
     * @example
     * ```ts
     * // Set the signed-in admin's own UI display language.
     * const me = await client.me.update({
     *   selected_locale: 'de',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/authentication/update-the-current-admin-profile | API reference}
     */
    update: (params: MeUpdateParams, options?: RequestOptions): Promise<MeResponse> =>
      this.request<MeResponse>('PATCH', '/me', { ...options, body: params }),
  }

  readonly updates = {
    /**
     * Whether a newer Spree release exists, from the server's daily update
     * check. Needs a client created with `jwtToken` for an admin who can
     * manage the store; a secret key gets a 404.
     *
     * @example
     * ```ts
     * // Needs a client created with `jwtToken`: a secret key is refused.
     * const status = await client.updates.get()
     * if (status.update_available) {
     *   console.log(`Spree ${status.latest_version} is available: ${status.latest_release_url}`)
     * }
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/check-for-a-newer-spree-release | API reference}
     */
    get: (options?: RequestOptions): Promise<UpdateStatus> =>
      this.request<UpdateStatus>('GET', '/updates', options),
  }

  readonly diagnostics = {
    /**
     * An anonymised report on this installation to attach to a bug report,
     * with `markdown` ready to paste into a GitHub issue. Needs a client
     * created with `jwtToken` for an admin who can manage the store; a secret
     * key gets a 404. `packages` lists the caller's own `@spree/*` packages
     * as `name@version`, reported in a Dashboard section.
     *
     * @example
     * ```ts
     * // Needs a client created with `jwtToken`: a secret key is refused.
     * const report = await client.diagnostics.get()
     * console.log(report.markdown)
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/get-the-diagnostics-report | API reference}
     */
    get: (params?: { packages?: string[] }, options?: RequestOptions): Promise<Diagnostics> =>
      this.request<Diagnostics>('GET', '/diagnostics', {
        ...options,
        params: { packages: params?.packages?.join(',') },
      }),
  }

  // ============================================
  // Dashboard
  // ============================================

  readonly reporting = {
    /**
     * Run a semantic reporting query against the registered metric/dimension vocabulary.
     *
     * @example
     * ```ts
     * const result = await client.reporting.query({
     *   metrics: ['total_sales', 'orders'],
     *   dimensions: [{ name: 'completed_at', grain: 'day' }],
     *   time_range: { preset: 'last_7_days' },
     *   compare: 'previous_period',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reports/run-a-reporting-query | API reference}
     */
    query: (query: ReportingQuery, options?: RequestOptions): Promise<ReportingResult> =>
      this.request<ReportingResult>('POST', '/reporting/query', { ...options, body: query }),

    /** Registry introspection — drives pickers and agent tool schemas. */
    schema: (options?: RequestOptions): Promise<ReportingSchema> =>
      this.request<ReportingSchema>('GET', '/reporting/schema', options),

    /** Store-wide saved reports: a contract query plus visualization config. */
    savedReports: {
      /**
       * @example
       * ```ts
       * const { data: savedReports } = await client.reporting.savedReports.list()
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reports/list-saved-reports | API reference}
       */
      list: (
        params?: ListParams<SavedReportFilters, SavedReportSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<SavedReport>> =>
        this.request<PaginatedResponse<SavedReport>>('GET', '/reporting/saved_reports', {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      get: (id: string, options?: RequestOptions): Promise<SavedReport> =>
        this.request<SavedReport>('GET', `/reporting/saved_reports/${id}`, options),

      /**
       * @example
       * ```ts
       * const savedReport = await client.reporting.savedReports.create({
       *   name: 'Orders by channel',
       *   description: 'Weekly review',
       *   query: { metrics: ['total_sales', 'orders'], dimensions: ['channel'] },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reports/create-a-saved-report | API reference}
       */
      create: (params: SavedReportCreateParams, options?: RequestOptions): Promise<SavedReport> =>
        this.request<SavedReport>('POST', '/reporting/saved_reports', { ...options, body: params }),

      /**
       * @example
       * ```ts
       * const savedReport = await client.reporting.savedReports.update('sq_UkLWZg9DAJ', {
       *   name: 'Sales by channel (monthly)',
       *   description: 'For the board pack',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reports/update-a-saved-report | API reference}
       */
      update: (
        id: string,
        params: SavedReportUpdateParams,
        options?: RequestOptions,
      ): Promise<SavedReport> =>
        this.request<SavedReport>('PATCH', `/reporting/saved_reports/${id}`, {
          ...options,
          body: params,
        }),

      delete: (id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/reporting/saved_reports/${id}`, options),
    },
  }

  readonly dashboard = {
    counters: (
      params?: { channel_id?: string },
      options?: RequestOptions,
    ): Promise<DashboardCounters> =>
      this.request<DashboardCounters>('GET', '/dashboard/counters', { ...options, params }),
  }

  // ============================================
  // Store Settings
  // ============================================

  readonly store = {
    /**
     * @example
     * ```ts
     * const store = await client.store.get()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/get-the-current-store | API reference}
     */
    get: (options?: RequestOptions): Promise<Store> =>
      this.request<Store>('GET', '/store', options),

    /**
     * @example
     * ```ts
     * const store = await client.store.update({
     *   name: 'My Store',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/update-the-current-store | API reference}
     */
    update: (params: StoreUpdateParams, options?: RequestOptions): Promise<Store> =>
      this.request<Store>('PATCH', '/store', { ...options, body: params }),

    /**
     * The pricing and inventory engines this store can choose between, and
     * whether each is usable — a provider whose integration is not connected
     * is listed but not selectable.
     */
    dataSources: (options?: RequestOptions): Promise<StoreDataSources> =>
      this.request<{ data: StoreDataSources }>('GET', '/store/data_sources', options).then(
        (r) => r.data,
      ),

    translations: this.parentScopedTranslations('/stores'),
  }

  /** The locales a merchant can translate content into for the current store. */
  readonly locales = {
    /**
     * @example
     * ```ts
     * const locales = await client.locales.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/list-supported-locales | API reference}
     */
    list: (options?: RequestOptions): Promise<Locale[]> =>
      this.request<{ data: Locale[] }>('GET', '/locales', options).then((r) => r.data),
  }

  /** Every translatable resource type and its translatable fields (registry). */
  readonly translatableResources = {
    /**
     * @example
     * ```ts
     * const resources = await client.translatableResources.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/list-translatable-resources | API reference}
     */
    list: (options?: RequestOptions): Promise<TranslatableResource[]> =>
      this.request<{ data: TranslatableResource[] }>(
        'GET',
        '/translatable_resources',
        options,
      ).then((r) => r.data),
  }

  /**
   * Translation writes that span multiple records (e.g. an option type plus
   * all its option values) in one atomic request. Each entry names its own
   * resource_type + resource_id; all succeed or none do.
   */
  readonly translations = {
    /**
     * Translation coverage across a whole resource type, for the centralized
     * Translations page.
     *
     * `resource_type` is sent as a plain param rather than through
     * `transformListParams`, which would wrap it into `q[resource_type]` and
     * leave the server without the one param it requires.
     *
     * @example
     * ```ts
     * // How much of each product is translated into each of the store's other languages.
     * const { data: coverage } = await client.translations.coverage('product', {
     *   search: 'espresso',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/translation-coverage-for-a-resource-type | API reference}
     */
    coverage: (
      resourceType: string,
      params?: ListParams & { search?: string } & Record<string, unknown>,
      options?: RequestOptions,
    ): Promise<{ data: TranslationCoverage; meta: PaginationMeta }> => {
      // `resource_type` and `search` are read as plain params by the server;
      // routing them through `transformListParams` would wrap both into
      // Ransack predicates (`q[resource_type]`) the controller never sees.
      const { page, limit, search, ...filters } = params ?? {}

      return this.request<{ data: TranslationCoverage; meta: PaginationMeta }>(
        'GET',
        '/translations',
        {
          ...options,
          params: {
            resource_type: resourceType,
            ...(page === undefined ? {} : { page: page as number }),
            ...(limit === undefined ? {} : { limit: limit as number }),
            ...(search === undefined ? {} : { search: search as string }),
            ...transformListParams(filters),
          },
        },
      )
    },

    /**
     * @example
     * ```ts
     * // All entries are saved together, or none are.
     * const translations = await client.translations.batch([
     *   {
     *     resource_type: 'option_type',
     *     resource_id: 'opt_UkLWZg9DAJ',
     *     values: { de: { label: 'Größe' } },
     *   },
     *   {
     *     resource_type: 'option_value',
     *     resource_id: 'optval_UkLWZg9DAJ',
     *     values: { de: { label: 'Klein' } },
     *   },
     * ])
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/batch-upsert-translations | API reference}
     */
    batch: (
      entries: TranslationBatchEntry[],
      options?: RequestOptions,
    ): Promise<ResourceTranslationsNode[]> =>
      this.request<{ data: ResourceTranslationsNode[] }>('POST', '/translations/batch', {
        ...options,
        body: { translations: entries },
      }).then((r) => r.data),
  }

  // ============================================
  // Products
  // ============================================

  readonly products = {
    /**
     * @example
     * ```ts
     * const { data: products } = await client.products.list({
     *   search: 'shirt',
     *   status_eq: 'active',
     *   sort: '-created_at',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/list-products | API reference}
     */
    list: (
      params?: ListParams<ProductSearchFilters, ProductSearchSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Product>> =>
      this.request<PaginatedResponse<Product>>('GET', '/products', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const product = await client.products.get('prod_86Rf07xd4z', {
     *   expand: ['variants', 'option_types'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/get-a-product | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('GET', `/products/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const product = await client.products.create({
     *   name: 'Premium T-Shirt',
     *   // Rich text: send HTML. Reads return this as plain text, plus
     *   // `description_html` with the markup.
     *   description: '<p>Soft, organic cotton.</p>',
     *   status: 'active',
     *   variants: [
     *     {
     *       sku: 'TSHIRT-S-NAVY',
     *       options: [
     *         { name: 'size', value: 'Small' },
     *         { name: 'color', value: 'navy' },
     *       ],
     *       prices: [
     *         { currency: 'USD', amount: '29.99' },
     *         { currency: 'EUR', amount: '27.99' },
     *       ],
     *       stock_levels: [{ stock_location_id: 'sloc_UkLWZg9DAJ', count_on_hand: 50 }],
     *     },
     *     {
     *       sku: 'TSHIRT-M-NAVY',
     *       options: [
     *         { name: 'size', value: 'Medium' },
     *         { name: 'color', value: 'navy' },
     *       ],
     *       prices: [{ currency: 'USD', amount: '29.99' }],
     *       stock_levels: [{ stock_location_id: 'sloc_UkLWZg9DAJ', count_on_hand: 30 }],
     *     },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/create-a-product | API reference}
     */
    create: (params: ProductCreateParams, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('POST', '/products', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const product = await client.products.update('prod_86Rf07xd4z', {
     *   name: 'Updated Name',
     *   status: 'active',
     *   tags: ['eco', 'sale'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/update-a-product | API reference}
     */
    update: (id: string, params: ProductUpdateParams, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.products.delete('prod_86Rf07xd4z')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/delete-a-product | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/products/${id}`, options),

    /**
     * Duplicate a product. Returns the freshly-created clone (status `draft`,
     * name prefixed "COPY OF"). Media is duplicated by default server-side.
     *
     * @example
     * ```ts
     * const copy = await client.products.clone('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/clone-a-product | API reference}
     */
    clone: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('POST', `/products/${id}/clone`, options),

    /**
     * Accept a product a seller submitted, putting it on sale. Refuses
     * anything not awaiting review — reaching `active` from elsewhere is an
     * ordinary status write.
     *
     * @example
     * ```ts
     * const product = await client.products.approve('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/approve-a-submitted-product | API reference}
     */
    approve: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/approve`, options),

    /**
     * Turn a submission down. The reason is shown to the seller, so they know
     * what to change before submitting again.
     *
     * @example
     * ```ts
     * // The seller sees the reason, fixes the product and submits it again.
     * const product = await client.products.reject('prod_86Rf07xd4z', {
     *   reason: 'Photos are too dark',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/reject-a-submitted-product | API reference}
     */
    reject: (
      id: string,
      params?: ProductRejectParams,
      options?: RequestOptions,
    ): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/reject`, { ...options, body: params }),

    /**
     * Put one product on sale, running its status workflow so the
     * `product.activated` event fires. Refuses a product awaiting review,
     * which is approved or rejected instead.
     *
     * @example
     * ```ts
     * const product = await client.products.activate('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/activate-a-product | API reference}
     */
    activate: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/activate`, options),

    /**
     * Archive one product, taking it off sale. Refuses a product awaiting review.
     *
     * @example
     * ```ts
     * const product = await client.products.archive('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/archive-a-product | API reference}
     */
    archive: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/archive`, options),

    /**
     * Take one product off sale, back to a draft. Refuses a product awaiting review.
     *
     * @example
     * ```ts
     * const product = await client.products.draft('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/move-a-product-back-to-draft | API reference}
     */
    draft: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/draft`, options),

    /**
     * Bulk-set `status` on a list of products. The server validates `status`
     * against the product status enum and reindexes affected products.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkStatusUpdate({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   status: 'archived',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-update-product-status | API reference}
     */
    bulkStatusUpdate: (
      params: ProductBulkStatusParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_status_update', { ...options, body: params }),

    /**
     * Attach every product in `ids` to every category in `category_ids`.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkAddToCategories({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   category_ids: ['cat_AbC123XyZ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-add-products-to-categories | API reference}
     */
    bulkAddToCategories: (
      params: ProductBulkCategoriesParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_add_to_categories', { ...options, body: params }),

    /**
     * Detach every product in `ids` from every category in `category_ids`.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkRemoveFromCategories({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   category_ids: ['cat_AbC123XyZ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-remove-products-from-categories | API reference}
     */
    bulkRemoveFromCategories: (
      params: ProductBulkCategoriesParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_remove_from_categories', { ...options, body: params }),

    /**
     * Hand-pick every product in `ids` into every collection in
     * `collection_ids`. Products a collection's rules already matched become
     * hand-picked in place; `collection_count` is how many collections applied.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkAddToCollections({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   collection_ids: ['coll_AbC123XyZq'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-add-products-to-collections | API reference}
     */
    bulkAddToCollections: (
      params: ProductBulkCollectionsParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_add_to_collections', { ...options, body: params }),

    /**
     * Detach every product in `ids` from every collection in `collection_ids`.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkRemoveFromCollections({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   collection_ids: ['coll_AbC123XyZq'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-remove-products-from-collections | API reference}
     */
    bulkRemoveFromCollections: (
      params: ProductBulkCollectionsParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_remove_from_collections', { ...options, body: params }),

    /**
     * Publish every product in `ids` on every channel in `channel_ids`.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkAddToChannels({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   channel_ids: ['channel_AbC123XyZ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-add-products-to-channels | API reference}
     */
    bulkAddToChannels: (
      params: ProductBulkChannelsParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_add_to_channels', { ...options, body: params }),

    /**
     * Unpublish every product in `ids` from every channel in `channel_ids`.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkRemoveFromChannels({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   channel_ids: ['channel_AbC123XyZ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-remove-products-from-channels | API reference}
     */
    bulkRemoveFromChannels: (
      params: ProductBulkChannelsParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_remove_from_channels', { ...options, body: params }),

    /**
     * Add each tag name to every product. Tags are upserted by name.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkAddTags({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   tags: ['summer', 'sale'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-add-tags-to-products | API reference}
     */
    bulkAddTags: (params: BulkTagsParams, options?: RequestOptions): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_add_tags', { ...options, body: params }),

    /**
     * Remove each tag name from every product. No-op for non-tagged.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkRemoveTags({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   tags: ['summer'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-remove-tags-from-products | API reference}
     */
    bulkRemoveTags: (
      params: BulkTagsParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_remove_tags', { ...options, body: params }),

    /**
     * Soft-delete a list of products.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkDestroy({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/bulk-delete-products | API reference}
     */
    bulkDestroy: (
      params: ProductBulkDestroyParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('DELETE', '/products/bulk_destroy', { ...options, body: params }),

    /**
     * The channels a product is published on, each with an optional window.
     * A product is sold on a channel only while a publication exists and its
     * window is open.
     */
    publications: this.channelPublications<
      ProductPublication,
      ProductPublicationCreateParams,
      ProductPublicationUpdateParams
    >('/products'),

    media: {
      /**
       * @example
       * ```ts
       * const { data: media } = await client.products.media.list('prod_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/list-product-media | API reference}
       */
      list: (
        productId: string,
        params?: ListParams<MediaFilters, MediaSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Media>> =>
        this.request<PaginatedResponse<Media>>('GET', `/products/${productId}/media`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * // Places a library file on the product. The file is shared, not copied.
       * const media = await client.products.media.create('prod_UkLWZg9DAJ', {
       *   source_media_id: 'media_UkLWZg9DAJ',
       *   alt: 'Front view',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/place-a-library-file-on-a-product | API reference}
       */
      create: (
        productId: string,
        params: MediaCreateParams,
        options?: RequestOptions,
      ): Promise<Media> =>
        this.request<Media>('POST', `/products/${productId}/media`, { ...options, body: params }),

      /**
       * @example
       * ```ts
       * const media = await client.products.media.update('prod_UkLWZg9DAJ', 'media_gbHJdmfrXB', {
       *   alt: 'Side view',
       *   position: 1,
       *   variant_ids: ['variant_UkLWZg9DAJ'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/update-product-media | API reference}
       */
      update: (
        productId: string,
        id: string,
        params: MediaUpdateParams,
        options?: RequestOptions,
      ): Promise<Media> =>
        this.request<Media>('PATCH', `/products/${productId}/media/${id}`, {
          ...options,
          body: params,
        }),

      delete: (productId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/products/${productId}/media/${id}`, options),
    },

    digitalAssets: {
      /**
       * @example
       * ```ts
       * const { data: digitalAssets } = await client.products.digitalAssets.list('prod_86Rf07xd4z')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/list-product-digital-assets | API reference}
       */
      list: (
        productId: string,
        params?: ListParams<DigitalAssetFilters, DigitalAssetSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<DigitalAsset>> =>
        this.request<PaginatedResponse<DigitalAsset>>(
          'GET',
          `/products/${productId}/digital_assets`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),

      /**
       * @example
       * ```ts
       * // `signed_id` comes from `files.upload()` with `visibility: 'private'`.
       * const digitalAsset = await client.products.digitalAssets.create('prod_86Rf07xd4z', {
       *   signed_id: 'eyJfcmFpbHMiOnsiZGF0YSI6MTIzfX0=--abc123',
       *   authorized_clicks: 5,
       *   authorized_days: 30,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/create-a-product-digital-asset | API reference}
       */
      create: (
        productId: string,
        params: DigitalAssetCreateParams,
        options?: RequestOptions,
      ): Promise<DigitalAsset> =>
        this.request<DigitalAsset>('POST', `/products/${productId}/digital_assets`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * // `null` falls back to the store's download settings.
       * const digitalAsset = await client.products.digitalAssets.update(
       *   'prod_86Rf07xd4z',
       *   'dig_k5nR8xLqPz',
       *   { authorized_clicks: 10, authorized_days: null },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/products/update-a-product-digital-asset | API reference}
       */
      update: (
        productId: string,
        id: string,
        params: DigitalAssetUpdateParams,
        options?: RequestOptions,
      ): Promise<DigitalAsset> =>
        this.request<DigitalAsset>('PATCH', `/products/${productId}/digital_assets/${id}`, {
          ...options,
          body: params,
        }),

      delete: (productId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/products/${productId}/digital_assets/${id}`, options),

      /**
       * The sources a merchant can pick for a new asset: the uploaded-file
       * default plus any host-registered provider. A host with only the default
       * gets a single-entry list.
       */
      providers: (
        productId: string,
        options?: RequestOptions,
      ): Promise<{ data: DigitalAssetProvider[] }> =>
        this.request<{ data: DigitalAssetProvider[] }>(
          'GET',
          `/products/${productId}/digital_assets/providers`,
          options,
        ),
    },

    variants: {
      /**
       * @example
       * ```ts
       * const { data: variants } = await client.products.variants.list('prod_86Rf07xd4z', {
       *   expand: ['prices', 'stock_levels'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/variants/list-product-variants | API reference}
       */
      list: (
        productId: string,
        params?: ListParams<VariantFilters, VariantSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Variant>> =>
        this.request<PaginatedResponse<Variant>>('GET', `/products/${productId}/variants`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * const variant = await client.products.variants.get('prod_86Rf07xd4z', 'variant_k5nR8xLq', {
       *   expand: ['prices', 'stock_levels'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/variants/get-a-variant | API reference}
       */
      get: (
        productId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<Variant> =>
        this.request<Variant>('GET', `/products/${productId}/variants/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * const variant = await client.products.variants.create('prod_86Rf07xd4z', {
       *   sku: 'TSHIRT-L-NAVY',
       *   options: [
       *     { name: 'size', value: 'Large' },
       *     { name: 'color', value: 'navy' },
       *   ],
       *   prices: [
       *     { currency: 'USD', amount: '29.99', compare_at_amount: '34.99' },
       *     { currency: 'EUR', amount: '27.99' },
       *   ],
       *   stock_levels: [{ stock_location_id: 'sloc_UkLWZg9DAJ', count_on_hand: 25 }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/variants/create-a-variant | API reference}
       */
      create: (
        productId: string,
        params: VariantCreateParams,
        options?: RequestOptions,
      ): Promise<Variant> =>
        this.request<Variant>('POST', `/products/${productId}/variants`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const variant = await client.products.variants.update('prod_86Rf07xd4z', 'variant_k5nR8xLq', {
       *   sku: 'UPDATED-SKU',
       *   stock_levels: [{ stock_location_id: 'sloc_UkLWZg9DAJ', count_on_hand: 75 }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/variants/update-a-variant | API reference}
       */
      update: (
        productId: string,
        id: string,
        params: VariantUpdateParams,
        options?: RequestOptions,
      ): Promise<Variant> =>
        this.request<Variant>('PATCH', `/products/${productId}/variants/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.products.variants.delete('prod_86Rf07xd4z', 'variant_k5nR8xLq')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/variants/delete-a-variant | API reference}
       */
      delete: (productId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/products/${productId}/variants/${id}`, options),

      media: {
        /**
         * @example
         * ```ts
         * const { data: media } = await client.products.variants.media.list(
         *   'prod_UkLWZg9DAJ',
         *   'variant_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/list-variant-media | API reference}
         */
        list: (
          productId: string,
          variantId: string,
          params?: ListParams<MediaFilters, MediaSort>,
          options?: RequestOptions,
        ): Promise<PaginatedResponse<Media>> =>
          this.request<PaginatedResponse<Media>>(
            'GET',
            `/products/${productId}/variants/${variantId}/media`,
            {
              ...options,
              params: params ? transformListParams(params) : undefined,
            },
          ),

        create: (
          productId: string,
          variantId: string,
          params: MediaCreateParams,
          options?: RequestOptions,
        ): Promise<Media> =>
          this.request<Media>('POST', `/products/${productId}/variants/${variantId}/media`, {
            ...options,
            body: params,
          }),

        update: (
          productId: string,
          variantId: string,
          id: string,
          params: MediaUpdateParams,
          options?: RequestOptions,
        ): Promise<Media> =>
          this.request<Media>('PATCH', `/products/${productId}/variants/${variantId}/media/${id}`, {
            ...options,
            body: params,
          }),

        delete: (
          productId: string,
          variantId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<void> =>
          this.request<void>(
            'DELETE',
            `/products/${productId}/variants/${variantId}/media/${id}`,
            options,
          ),
      },
    },

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.product),

    translations: this.parentScopedTranslations('/products'),
  }

  // ============================================
  // Digital links
  // ============================================

  /**
   * Download grants issued to customers when an order is placed. They are never
   * created by hand — `reset` gives a customer their allowance back.
   */
  readonly digitalLinks = {
    /**
     * @example
     * ```ts
     * const { data: digitalLinks } = await client.digitalLinks.list({
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-digital-links | API reference}
     */
    list: (
      params?: ListParams<DigitalLinkFilters, DigitalLinkSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DigitalLink>> =>
      this.request<PaginatedResponse<DigitalLink>>('GET', '/digital_links', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const digitalLink = await client.digitalLinks.retrieve('dl_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/get-a-digital-link | API reference}
     */
    retrieve: (id: string, options?: RequestOptions): Promise<DigitalLink> =>
      this.request<DigitalLink>('GET', `/digital_links/${id}`, options),

    /**
     * @example
     * ```ts
     * const digitalLink = await client.digitalLinks.reset('dl_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/reset-a-digital-link | API reference}
     */
    reset: (id: string, options?: RequestOptions): Promise<DigitalLink> =>
      this.request<DigitalLink>('PATCH', `/digital_links/${id}/reset`, options),
  }

  // ============================================
  // Orders
  // ============================================

  readonly orders = {
    /**
     * @example
     * ```ts
     * const { data: orders, meta } = await client.orders.list({
     *   status_eq: 'placed',
     *   completed_at_gt: '2026-01-01',
     *   sort: '-completed_at',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-orders | API reference}
     */
    list: (
      params?: ListParams<OrderFilters, OrderSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Order>> =>
      this.request<PaginatedResponse<Order>>('GET', '/orders', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const order = await client.orders.get('or_UkLWZg9DAJ', {
     *   expand: ['items', 'fulfillments', 'payments', 'customer'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/show-an-order | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Order> =>
      this.request<Order>('GET', `/orders/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // One-shot order create: customer, items, addresses, market, channel,
     * // notes, metadata, and a coupon code in a single call. Everything
     * // except `email` is optional.
     * const order = await client.orders.create({
     *   email: 'jane@example.com',
     *   customer_id: 'cus_UkLWZg9DAJ', // Existing customer; omit for guest orders
     *   use_customer_default_address: false, // true to copy the customer's saved addresses
     *
     *   currency: 'USD',
     *   market_id: 'mkt_UkLWZg9DAJ',
     *   channel_id: 'ch_UkLWZg9DAJ', // Optional — defaults to the store's primary channel
     *   locale: 'en-US',
     *
     *   // Pin the order's preferred fulfillment location. Order Routing's
     *   // built-in PreferredLocation rule ranks this location first when
     *   // it stocks the cart's items; if it doesn't, routing falls back
     *   // to the next rule (Minimize Splits → Default Location).
     *   preferred_stock_location_id: 'sloc_UkLWZg9DAJ',
     *
     *   customer_note: 'Please leave at the front desk.',
     *   // Rich text: send HTML. Reads return this as plain text, plus
     *   // `internal_note_html` with the markup.
     *   internal_note: '<p>VIP customer — handle with care.</p>',
     *   metadata: {
     *     external_reference: 'subscription_invoice_2026_04',
     *     source: 'recurring-engine',
     *   },
     *
     *   // Items: each variant_id + quantity. Optional metadata per line.
     *   items: [
     *     { variant_id: 'variant_k5nR8xLq', quantity: 2 },
     *     { variant_id: 'variant_QXyZ12abCD', quantity: 1, metadata: { gift: true } },
     *   ],
     *
     *   // Provide addresses inline OR by ID (existing customer addresses).
     *   shipping_address: {
     *     first_name: 'Jane',
     *     last_name: 'Doe',
     *     address1: '350 Fifth Avenue',
     *     address2: 'Floor 42',
     *     city: 'New York',
     *     postal_code: '10118',
     *     country_code: 'US',
     *     state_code: 'NY',
     *     phone: '+1 212 555 1234',
     *     company: 'Acme Inc.',
     *   },
     *   // shipping_address_id: 'addr_UkLWZg9DAJ',  // alternative to inline
     *
     *   billing_address: {
     *     first_name: 'Jane',
     *     last_name: 'Doe',
     *     address1: '350 Fifth Avenue',
     *     city: 'New York',
     *     postal_code: '10118',
     *     country_code: 'US',
     *     state_code: 'NY',
     *     phone: '+1 212 555 1234',
     *   },
     *   // billing_address_id: 'addr_UkLWZg9DAJ',
     *
     *   // Optional. Invalid codes are non-fatal — the order is created either way.
     *   coupon_code: 'WELCOME10',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/create-a-draft-order | API reference}
     */
    create: (params: OrderCreateParams, options?: RequestOptions): Promise<Order> =>
      this.request<Order>('POST', '/orders', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const order = await client.orders.update('or_UkLWZg9DAJ', {
     *   email: 'updated@example.com',
     *   internal_note: '<p>VIP — gift wrap on next order</p>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/update-an-order | API reference}
     */
    update: (id: string, params: OrderUpdateParams, options?: RequestOptions): Promise<Order> =>
      this.request<Order>('PATCH', `/orders/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.orders.delete('or_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/delete-a-draft-order | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/orders/${id}`, options),

    /**
     * An order holding several sellers' goods divides into one order per
     * seller, and the group it produced is what comes back — narrow the result
     * with `isOrderGroup`.
     *
     * @example
     * ```ts
     * const result = await client.orders.complete('or_UkLWZg9DAJ', {
     *   notify_customer: true,
     * })
     *
     * // An order holding several sellers' goods becomes one order per seller.
     * const orders = isOrderGroup(result) ? result.orders : [result]
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/complete-an-order | API reference}
     */
    complete: (
      id: string,
      params?: OrderCompleteParams,
      options?: RequestOptions,
    ): Promise<Order | OrderGroup> =>
      this.request<Order | OrderGroup>('PATCH', `/orders/${id}/complete`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * // A split checkout: the payment is shared, so what comes back is this order's
     * // own share. refund_amount names part of that share, keeping the rest back.
     * const order = await client.orders.cancel('or_UkLWZg9DAJ', {
     *   cancel_reason_id: 'ocr_UkLWZg9DAJ',
     *   cancel_note: 'Supplier could not deliver in time',
     *   refund_payments: true,
     *   refund_amount: '25.00',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/cancel-an-order | API reference}
     */
    cancel: (id: string, params?: OrderCancelParams, options?: RequestOptions): Promise<Order> =>
      this.request<Order>('PATCH', `/orders/${id}/cancel`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const order = await client.orders.approve('or_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/approve-an-order | API reference}
     */
    approve: (id: string, options?: RequestOptions): Promise<Order> =>
      this.request<Order>('PATCH', `/orders/${id}/approve`, options),

    /**
     * @example
     * ```ts
     * await client.orders.resendConfirmation('or_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/resend-confirmation-email | API reference}
     */
    resendConfirmation: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('POST', `/orders/${id}/resend_confirmation`, options),

    /**
     * Re-sends the "your files are ready" email. No-op when the order has no downloads.
     *
     * @example
     * ```ts
     * await client.orders.resendDigitalLinks('or_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/resend-digital-download-links | API reference}
     */
    resendDigitalLinks: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('POST', `/orders/${id}/resend_digital_links`, options),

    giftCards: {
      /**
       * @example
       * ```ts
       * await client.orders.giftCards.apply('or_UkLWZg9DAJ', {
       *   code: 'GIFT-XXXX-YYYY',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/apply-a-gift-card-to-an-order | API reference}
       */
      apply: (
        orderId: string,
        params: GiftCardApplyParams,
        options?: RequestOptions,
      ): Promise<unknown> =>
        this.request('POST', `/orders/${orderId}/gift_cards`, { ...options, body: params }),

      /**
       * @example
       * ```ts
       * await client.orders.giftCards.remove('or_UkLWZg9DAJ', 'gc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/remove-a-gift-card-from-an-order | API reference}
       */
      remove: (orderId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/gift_cards/${id}`, options),
    },

    storeCredits: {
      /**
       * @example
       * ```ts
       * const order = await client.orders.storeCredits.apply('or_UkLWZg9DAJ', {
       *   amount: '25.00',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/apply-customers-store-credit-to-an-order | API reference}
       */
      apply: (
        orderId: string,
        params?: StoreCreditApplyParams,
        options?: RequestOptions,
      ): Promise<Order> =>
        this.request<Order>('POST', `/orders/${orderId}/store_credits`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.orders.storeCredits.remove('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/remove-store-credit-from-an-order | API reference}
       */
      remove: (orderId: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/store_credits`, options),
    },

    items: {
      /**
       * @example
       * ```ts
       * const { data: items } = await client.orders.items.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-order-items | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<LineItemFilters, LineItemSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<LineItem>> =>
        this.request<PaginatedResponse<LineItem>>('GET', `/orders/${orderId}/items`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * const item = await client.orders.items.get('or_UkLWZg9DAJ', 'li_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/show-an-item | API reference}
       */
      get: (
        orderId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<LineItem> =>
        this.request<LineItem>('GET', `/orders/${orderId}/items/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * const item = await client.orders.items.create('or_UkLWZg9DAJ', {
       *   variant_id: 'variant_k5nR8xLq',
       *   quantity: 2,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/add-an-item | API reference}
       */
      create: (
        orderId: string,
        params: LineItemCreateParams,
        options?: RequestOptions,
      ): Promise<LineItem> =>
        this.request<LineItem>('POST', `/orders/${orderId}/items`, { ...options, body: params }),

      /**
       * @example
       * ```ts
       * const item = await client.orders.items.update('or_UkLWZg9DAJ', 'li_UkLWZg9DAJ', {
       *   quantity: 5,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/update-an-item | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: LineItemUpdateParams,
        options?: RequestOptions,
      ): Promise<LineItem> =>
        this.request<LineItem>('PATCH', `/orders/${orderId}/items/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.orders.items.delete('or_UkLWZg9DAJ', 'li_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/remove-an-item | API reference}
       */
      delete: (orderId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/items/${id}`, options),
    },

    fulfillments: {
      /**
       * @example
       * ```ts
       * const { data: fulfillments } = await client.orders.fulfillments.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/list-fulfillments | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<FulfillmentFilters, FulfillmentSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Fulfillment>> =>
        this.request<PaginatedResponse<Fulfillment>>('GET', `/orders/${orderId}/fulfillments`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.get('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/show-a-shipment | API reference}
       */
      get: (
        orderId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<Fulfillment> =>
        this.request<Fulfillment>('GET', `/orders/${orderId}/fulfillments/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.create('or_UkLWZg9DAJ', {
       *   stock_location_id: 'sloc_UkLWZg9DAJ',
       *   tracking: 'INPOST-12345',
       *   delivery_method_id: 'dm_UkLWZg9DAJ',
       *   status: 'shipped',
       *   items: [{ item_id: 'li_UkLWZg9DAJ', quantity: 1 }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/create-a-fulfillment | API reference}
       */
      create: (
        orderId: string,
        params: FulfillmentCreateParams,
        options?: RequestOptions,
      ): Promise<Fulfillment> =>
        this.request<Fulfillment>('POST', `/orders/${orderId}/fulfillments`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.update('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ', {
       *   tracking: '1Z999AA10123456784',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/update-a-shipment | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: FulfillmentUpdateParams,
        options?: RequestOptions,
      ): Promise<Fulfillment> =>
        this.request<Fulfillment>('PATCH', `/orders/${orderId}/fulfillments/${id}`, {
          ...options,
          body: params,
        }),

      // Passing `items` ships only those quantities: they are split into a new
      // fulfillment, which is what comes back — the addressed fulfillment keeps
      // the remainder and stays open.
      /**
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.fulfill('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/fulfill-a-fulfillment | API reference}
       */
      fulfill: (
        orderId: string,
        id: string,
        params?: FulfillmentFulfillParams,
        options?: RequestOptions,
      ): Promise<Fulfillment> =>
        this.request<Fulfillment>('PATCH', `/orders/${orderId}/fulfillments/${id}/fulfill`, {
          ...options,
          body: params,
        }),

      // Confirms the customer received the goods. Staff can record this by
      // hand — a merchant with no carrier integration still needs a delivered
      // state — and carriers reach the same endpoint through their webhooks.
      /**
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.markDelivered(
       *   'or_UkLWZg9DAJ',
       *   'ful_UkLWZg9DAJ',
       *   { delivered_at: '2026-08-11T09:30:00Z' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/mark-a-fulfillment-delivered | API reference}
       */
      markDelivered: (
        orderId: string,
        id: string,
        params?: FulfillmentMarkDeliveredParams,
        options?: RequestOptions,
      ): Promise<Fulfillment> =>
        this.request<Fulfillment>('PATCH', `/orders/${orderId}/fulfillments/${id}/mark_delivered`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.cancel('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/cancel-a-fulfillment | API reference}
       */
      cancel: (orderId: string, id: string, options?: RequestOptions): Promise<Fulfillment> =>
        this.request<Fulfillment>('PATCH', `/orders/${orderId}/fulfillments/${id}/cancel`, options),

      /**
       * The carrier documents bought or uploaded for a parcel. Creating one
       * with no body buys it through the parcel's carrier account; creating it
       * with a `file_signed_id` (from `files.upload()`) records
       * postage the merchant bought elsewhere. To print one, fetch
       * `download_url` with the `Authorization` header and drive the browser
       * download from a Blob — the bytes are streamed through the API rather
       * than served from storage.
       */
      labels: {
        /**
         * @example
         * ```ts
         * const { data: labels } = await client.orders.fulfillments.labels.list(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/shipping-labels/list-shipping-labels | API reference}
         */
        list: (
          orderId: string,
          fulfillmentId: string,
          options?: RequestOptions,
        ): Promise<{ data: ShippingLabel[] }> =>
          this.request<{ data: ShippingLabel[] }>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels`,
            options,
          ),

        /**
         * @example
         * ```ts
         * const label = await client.orders.fulfillments.labels.get(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'lbl_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/shipping-labels/get-a-shipping-label | API reference}
         */
        get: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels/${id}`,
            options,
          ),

        /**
         * @example
         * ```ts
         * // With no body, the parcel's carrier account buys the label.
         * const label = await client.orders.fulfillments.labels.create('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ')
         *
         * // The tracking number is now on the parcel's first delivery, and the label is
         * // ready to print. What the merchant paid the carrier is label.display_cost.
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/shipping-labels/buy-or-record-a-shipping-label | API reference}
         */
        create: (
          orderId: string,
          fulfillmentId: string,
          params?: ShippingLabelCreateParams,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>(
            'POST',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels`,
            { ...options, body: params },
          ),

        /**
         * Asks the carrier to refund a purchased label. The answer is
         * `refunded` when the carrier settled at once, `refund_requested` when
         * it will decide later. Uploaded labels cannot be refunded.
         *
         * @example
         * ```ts
         * const label = await client.orders.fulfillments.labels.refund(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'lbl_UkLWZg9DAJ',
         * )
         *
         * // 'refunded' when the carrier settled at once, 'refund_requested' when it
         * // will answer later.
         * const outcome = label.status
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/shipping-labels/refund-a-shipping-label | API reference}
         */
        refund: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>(
            'PATCH',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels/${id}/refund`,
            options,
          ),

        /**
         * Uploaded labels only — a purchased label is refunded instead.
         *
         * @example
         * ```ts
         * // Only a label recorded from an uploaded file can be deleted; refund a bought one.
         * await client.orders.fulfillments.labels.delete('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ', 'lbl_UkLWZg9DAJ')
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/shipping-labels/delete-an-uploaded-label | API reference}
         */
        delete: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<void> =>
          this.request<void>(
            'DELETE',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels/${id}`,
            options,
          ),
      },

      /**
       * The tracked consignments of a parcel — one per tracking number, each
       * carrying the carrier status last reported. A fulfillment's own
       * `tracking` field summarizes the first of them.
       */
      deliveries: {
        /**
         * @example
         * ```ts
         * const { data: deliveries } = await client.orders.fulfillments.deliveries.list(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         * )
         *
         * // Each carries its own carrier status: pending, in_transit, delivered, ...
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/deliveries/list-deliveries | API reference}
         */
        list: (
          orderId: string,
          fulfillmentId: string,
          options?: RequestOptions,
        ): Promise<{ data: Delivery[] }> =>
          this.request<{ data: Delivery[] }>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries`,
            options,
          ),

        get: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<Delivery> =>
          this.request<Delivery>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries/${id}`,
            options,
          ),

        /**
         * @example
         * ```ts
         * // A second box, or a freight consignment: the carrier is free text, so a
         * // forwarder's PRO number is as valid as a parcel number.
         * const delivery = await client.orders.fulfillments.deliveries.create(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   { tracking_number: 'PRO-4471923', carrier: 'Estes Freight' },
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/deliveries/record-a-delivery | API reference}
         */
        create: (
          orderId: string,
          fulfillmentId: string,
          params: DeliveryCreateParams,
          options?: RequestOptions,
        ): Promise<Delivery> =>
          this.request<Delivery>(
            'POST',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries`,
            { ...options, body: params },
          ),

        /**
         * A corrected tracking number starts the carrier journey over.
         *
         * @example
         * ```ts
         * // A corrected number resets the carrier status to `pending`.
         * const delivery = await client.orders.fulfillments.deliveries.update(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'dlv_UkLWZg9DAJ',
         *   { tracking_number: '1Z999AA10123456784', carrier: 'UPS' },
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/deliveries/correct-a-delivery | API reference}
         */
        update: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          params: DeliveryUpdateParams,
          options?: RequestOptions,
        ): Promise<Delivery> =>
          this.request<Delivery>(
            'PATCH',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries/${id}`,
            { ...options, body: params },
          ),

        /**
         * Refused for a consignment a label minted — refund the label.
         *
         * @example
         * ```ts
         * await client.orders.fulfillments.deliveries.delete(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'dlv_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/deliveries/delete-a-delivery | API reference}
         */
        delete: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<void> =>
          this.request<void>(
            'DELETE',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries/${id}`,
            options,
          ),

        /**
         * Staff confirming one consignment arrived. The parcel becomes
         * delivered once every one of its consignments has.
         *
         * @example
         * ```ts
         * // Staff confirming one consignment arrived. The fulfillment follows once
         * // every one of its consignments has.
         * const delivery = await client.orders.fulfillments.deliveries.markDelivered(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'dlv_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/deliveries/mark-a-delivery-delivered | API reference}
         */
        markDelivered: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          params?: DeliveryMarkDeliveredParams,
          options?: RequestOptions,
        ): Promise<Delivery> =>
          this.request<Delivery>(
            'PATCH',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries/${id}/mark_delivered`,
            { ...options, body: params },
          ),
      },

      // Returns every fulfillment on the order, since a split re-shapes the
      // source as well as creating the new one (and destroys the source when
      // it is fully drained).
      /**
       * @example
       * ```ts
       * // Splitting moves a quantity of one variant into its own fulfillment, so the
       * // response is the order's full set: the source is re-shaped, and disappears
       * // when the split drains it. Pass stock_location_id to send the new
       * // fulfillment out from a different origin.
       * const { data: fulfillments } = await client.orders.fulfillments.split(
       *   'or_UkLWZg9DAJ',
       *   'ful_UkLWZg9DAJ',
       *   {
       *     variant_id: 'variant_86Rf07xd4z',
       *     quantity: 1,
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/fulfillments/split-a-fulfillment | API reference}
       */
      split: (
        orderId: string,
        id: string,
        params: FulfillmentSplitParams,
        options?: RequestOptions,
      ): Promise<{ data: Fulfillment[] }> =>
        this.request<{ data: Fulfillment[] }>(
          'PATCH',
          `/orders/${orderId}/fulfillments/${id}/split`,
          {
            ...options,
            body: params,
          },
        ),
    },

    returns: {
      /**
       * @example
       * ```ts
       * const { data: returns } = await client.orders.returns.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-order-returns | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<ReturnFilters, ReturnSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Return>> =>
        this.request<PaginatedResponse<Return>>('GET', `/orders/${orderId}/returns`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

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
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.create('or_UkLWZg9DAJ', {
       *   reason_id: 'rar_UkLWZg9DAJ',
       *   items: [{ fulfillment_item_id: 'fi_UkLWZg9DAJ', quantity: 1 }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/create-a-return | API reference}
       */
      create: (
        orderId: string,
        params: ReturnCreateParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('POST', `/orders/${orderId}/returns`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.update('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
       *   stock_location_id: 'sloc_UkLWZg9DAJ',
       *   memo: 'Send to the returns warehouse',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/update-a-return | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: ReturnUpdateParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.approve('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/approve-a-return | API reference}
       */
      approve: (orderId: string, id: string, options?: RequestOptions): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/approve`, options),

      /**
       * @example
       * ```ts
       * // Omit `items` to receive every unit still to come as resellable. Name a line
       * // twice to receive part of it as resellable and part not.
       * const orderReturn = await client.orders.returns.receive('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
       *   items: [
       *     { return_line_item_id: 'rli_UkLWZg9DAJ', quantity: 2, resellable: true },
       *     { return_line_item_id: 'rli_UkLWZg9DAJ', quantity: 1, resellable: false },
       *   ],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/receive-a-return | API reference}
       */
      receive: (
        orderId: string,
        id: string,
        params?: ReturnReceiveParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/receive`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.refund('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
       *   amount: '29.99',
       *   refund_method: 'original_payment',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/refund-a-return | API reference}
       */
      refund: (
        orderId: string,
        id: string,
        params?: ReturnRefundParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/refund`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.cancel('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
       *   reason: 'Customer decided to keep the item',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/cancel-a-return | API reference}
       */
      cancel: (
        orderId: string,
        id: string,
        params?: ReturnCancelParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/cancel`, {
          ...options,
          body: params,
        }),

      /**
       * The prepaid label for the parcel coming back. Bought through the
       * carrier that shipped the goods out, or recorded from a file when the
       * merchant bought postage elsewhere — the same shape as a fulfillment's
       * labels, owned by the return instead.
       *
       * The customer downloads it from the storefront; this is the merchant's
       * side of the same record.
       */
      labels: {
        /**
         * @example
         * ```ts
         * const { data: labels } = await client.orders.returns.labels.list('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ')
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-return-labels | API reference}
         */
        list: (
          orderId: string,
          returnId: string,
          options?: RequestOptions,
        ): Promise<{ data: ShippingLabel[] }> =>
          this.request<{ data: ShippingLabel[] }>(
            'GET',
            `/orders/${orderId}/returns/${returnId}/labels`,
            options,
          ),

        get: (
          orderId: string,
          returnId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>(
            'GET',
            `/orders/${orderId}/returns/${returnId}/labels/${id}`,
            options,
          ),

        create: (
          orderId: string,
          returnId: string,
          params?: ShippingLabelCreateParams,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>('POST', `/orders/${orderId}/returns/${returnId}/labels`, {
            ...options,
            body: params,
          }),

        /**
         * @example
         * ```ts
         * const label = await client.orders.returns.labels.refund(
         *   'or_UkLWZg9DAJ',
         *   'ret_UkLWZg9DAJ',
         *   'lbl_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/refund-a-return-label | API reference}
         */
        refund: (
          orderId: string,
          returnId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>(
            'PATCH',
            `/orders/${orderId}/returns/${returnId}/labels/${id}/refund`,
            options,
          ),

        /** Uploaded labels only — a purchased label is refunded instead. */
        delete: (
          orderId: string,
          returnId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<void> =>
          this.request<void>(
            'DELETE',
            `/orders/${orderId}/returns/${returnId}/labels/${id}`,
            options,
          ),
      },
    },

    exchanges: {
      /**
       * @example
       * ```ts
       * const { data: exchanges } = await client.orders.exchanges.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-order-exchanges | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<ExchangeFilters, ExchangeSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Exchange>> =>
        this.request<PaginatedResponse<Exchange>>('GET', `/orders/${orderId}/exchanges`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      get: (
        orderId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('GET', `/orders/${orderId}/exchanges/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.create('or_UkLWZg9DAJ', {
       *   reason_id: 'rar_UkLWZg9DAJ',
       *   stock_location_id: 'sloc_UkLWZg9DAJ',
       *   items: [
       *     { fulfillment_item_id: 'fi_UkLWZg9DAJ', new_variant_id: 'variant_k5nR8xLq', quantity: 1 },
       *   ],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/create-an-exchange | API reference}
       */
      create: (
        orderId: string,
        params: ExchangeCreateParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('POST', `/orders/${orderId}/exchanges`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.update('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ', {
       *   memo: 'Customer prefers the larger size',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/update-an-exchange | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: ExchangeUpdateParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.approve('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/approve-an-exchange | API reference}
       */
      approve: (orderId: string, id: string, options?: RequestOptions): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/approve`, options),

      /**
       * @example
       * ```ts
       * // Omit `items` to receive every unit still to come as resellable.
       * const exchange = await client.orders.exchanges.receive('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ', {
       *   items: [{ exchange_line_item_id: 'eli_UkLWZg9DAJ', quantity: 1, resellable: false }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/receive-an-exchange | API reference}
       */
      receive: (
        orderId: string,
        id: string,
        params?: ExchangeReceiveParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/receive`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.fulfill('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ', {
       *   refund_method: 'store_credit',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/fulfill-an-exchange | API reference}
       */
      fulfill: (
        orderId: string,
        id: string,
        params?: ExchangeFulfillParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/fulfill`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.cancel('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ', {
       *   reason: 'Customer kept the original item',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/cancel-an-exchange | API reference}
       */
      cancel: (
        orderId: string,
        id: string,
        params?: ExchangeCancelParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/cancel`, {
          ...options,
          body: params,
        }),
    },

    claims: {
      /**
       * @example
       * ```ts
       * const { data: claims } = await client.orders.claims.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-order-claims | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<ClaimFilters, ClaimSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Claim>> =>
        this.request<PaginatedResponse<Claim>>('GET', `/orders/${orderId}/claims`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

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
       * @example
       * ```ts
       * // The customer keeps the goods: nothing comes back, so no return is opened.
       * const claim = await client.orders.claims.create('or_UkLWZg9DAJ', {
       *   reason_id: 'clr_UkLWZg9DAJ',
       *   memo: 'Arrived with a cracked lid',
       *   items: [
       *     {
       *       line_item_id: 'li_UkLWZg9DAJ',
       *       quantity: 1,
       *       description: 'Lid cracked in transit',
       *       send_replacement: true,
       *     },
       *   ],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/create-a-claim | API reference}
       */
      create: (
        orderId: string,
        params: ClaimCreateParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('POST', `/orders/${orderId}/claims`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.update('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ', {
       *   memo: 'Photos received from the customer',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/update-a-claim | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: ClaimUpdateParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.approve('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/approve-a-claim | API reference}
       */
      approve: (orderId: string, id: string, options?: RequestOptions): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/approve`, options),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.resolve('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ', {
       *   resolution: 'refund_and_replacement',
       *   refund_method: 'original_payment',
       *   amount: '5.00',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/resolve-a-claim | API reference}
       */
      resolve: (
        orderId: string,
        id: string,
        params: ClaimResolveParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/resolve`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.deny('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ', {
       *   reason: 'Damage is not covered after 30 days',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/deny-a-claim | API reference}
       */
      deny: (
        orderId: string,
        id: string,
        params?: ClaimDenyParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/deny`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.cancel('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ', {
       *   reason: 'Opened by mistake',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/cancel-a-claim | API reference}
       */
      cancel: (
        orderId: string,
        id: string,
        params?: ClaimCancelParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/cancel`, {
          ...options,
          body: params,
        }),
    },

    payments: {
      /**
       * @example
       * ```ts
       * const { data: payments } = await client.orders.payments.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payments/list-payments | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<PaymentFilters, PaymentSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Payment>> =>
        this.request<PaginatedResponse<Payment>>('GET', `/orders/${orderId}/payments`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * const payment = await client.orders.payments.get('or_UkLWZg9DAJ', 'pay_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payments/show-a-payment | API reference}
       */
      get: (
        orderId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<Payment> =>
        this.request<Payment>('GET', `/orders/${orderId}/payments/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * const payment = await client.orders.payments.create('or_UkLWZg9DAJ', {
       *   payment_method_id: 'pm_UkLWZg9DAJ',
       *   amount: '99.99',
       *   source_id: 'cc_UkLWZg9DAJ',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payments/create-a-payment | API reference}
       */
      create: (
        orderId: string,
        params: PaymentCreateParams,
        options?: RequestOptions,
      ): Promise<Payment> =>
        this.request<Payment>('POST', `/orders/${orderId}/payments`, { ...options, body: params }),

      /**
       * Captures the payment: the full authorized amount, or `amount` for a partial capture.
       *
       * @example
       * ```ts
       * const payment = await client.orders.payments.capture('or_UkLWZg9DAJ', 'pay_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payments/capture-a-payment | API reference}
       */
      capture: (
        orderId: string,
        id: string,
        params?: PaymentCaptureParams,
        options?: RequestOptions,
      ): Promise<Payment> =>
        this.request<Payment>('PATCH', `/orders/${orderId}/payments/${id}/capture`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const payment = await client.orders.payments.void('or_UkLWZg9DAJ', 'pay_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payments/void-a-payment | API reference}
       */
      void: (orderId: string, id: string, options?: RequestOptions): Promise<Payment> =>
        this.request<Payment>('PATCH', `/orders/${orderId}/payments/${id}/void`, options),

      /**
       * Authorizes a payment on its saved card, with no buyer present.
       *
       * @example
       * ```ts
       * const payment = await client.orders.payments.authorize('or_UkLWZg9DAJ', 'pay_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payments/authorize-a-payment | API reference}
       */
      authorize: (orderId: string, id: string, options?: RequestOptions): Promise<Payment> =>
        this.request<Payment>('PATCH', `/orders/${orderId}/payments/${id}/authorize`, options),
    },

    refunds: {
      /**
       * @example
       * ```ts
       * const { data: refunds } = await client.orders.refunds.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/refunds/list-refunds | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<RefundFilters, RefundSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Refund>> =>
        this.request<PaginatedResponse<Refund>>('GET', `/orders/${orderId}/refunds`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * const refund = await client.orders.refunds.create('or_UkLWZg9DAJ', {
       *   payment_id: 'pay_UkLWZg9DAJ',
       *   amount: '5.00',
       *   refund_reason_id: 'rr_UkLWZg9DAJ',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/refunds/create-a-refund | API reference}
       */
      create: (
        orderId: string,
        params: RefundCreateParams,
        options?: RequestOptions,
      ): Promise<Refund> =>
        this.request<Refund>('POST', `/orders/${orderId}/refunds`, { ...options, body: params }),
    },

    /**
     * The order's timeline, newest first: its placement, payments, refunds,
     * shipments, changes, returns, exchanges and claims, the emails sent to the
     * customer, and staff comments.
     */
    activities: {
      /**
       * @example
       * ```ts
       * const activities = await client.orders.activities.list('or_UkLWZg9DAJ', {
       *   expand: ['actor', 'order_change.actions.variant'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-order-activities | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<ActivityFilters, ActivitySort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Activity>> =>
        this.request<PaginatedResponse<Activity>>('GET', `/orders/${orderId}/activities`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * Adds a staff comment.
       *
       * @example
       * ```ts
       * const comment = await client.orders.activities.create('or_UkLWZg9DAJ', {
       *   body: 'Customer asked to hold the parcel until Monday.',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/comment-on-an-order | API reference}
       */
      create: (
        orderId: string,
        params: ActivityCreateParams,
        options?: RequestOptions,
      ): Promise<Activity> =>
        this.request<Activity>('POST', `/orders/${orderId}/activities`, {
          ...options,
          body: params,
        }),

      /**
       * Rewrites a comment the caller wrote.
       *
       * @example
       * ```ts
       * const comment = await client.orders.activities.update('or_UkLWZg9DAJ', 'act_UkLWZg9DAJ', {
       *   body: 'Customer asked to hold the parcel until Tuesday.',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/edit-a-comment | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: ActivityUpdateParams,
        options?: RequestOptions,
      ): Promise<Activity> =>
        this.request<Activity>('PATCH', `/orders/${orderId}/activities/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * Deletes a comment the caller wrote.
       *
       * @example
       * ```ts
       * await client.orders.activities.delete('or_UkLWZg9DAJ', 'act_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/delete-a-comment | API reference}
       */
      delete: (orderId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/activities/${id}`, options),
    },

    /**
     * Changes to a placed order — admin edits, and the restocks and
     * replacement shipments of its returns, exchanges and claims. Preview a
     * change, then create it with `confirm: true` to apply it in one call.
     * Draft orders are edited through `orders.update` instead.
     */
    orderChanges: {
      /**
       * @example
       * ```ts
       * const orderChanges = await client.orders.orderChanges.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-order-changes | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<OrderChangeFilters, OrderChangeSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<OrderChange>> =>
        this.request<PaginatedResponse<OrderChange>>('GET', `/orders/${orderId}/order_changes`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      get: (orderId: string, id: string, options?: RequestOptions): Promise<OrderChange> =>
        this.request<OrderChange>('GET', `/orders/${orderId}/order_changes/${id}`, options),

      /**
       * @example
       * ```ts
       * const orderChange = await client.orders.orderChanges.create('or_UkLWZg9DAJ', {
       *   confirm: true,
       *   actions: [
       *     { kind: 'update_item', line_item_id: 'li_UkLWZg9DAJ', quantity: 2 },
       *     { kind: 'add_item', variant_id: 'variant_UkLWZg9DAJ', quantity: 1 },
       *   ],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/create-an-order-change | API reference}
       */
      create: (
        orderId: string,
        params: OrderChangeCreateParams,
        options?: RequestOptions,
      ): Promise<OrderChange> =>
        this.request<OrderChange>('POST', `/orders/${orderId}/order_changes`, {
          ...options,
          body: params,
        }),

      /**
       * The totals the order would have after the change. Nothing is saved.
       *
       * @example
       * ```ts
       * const preview = await client.orders.orderChanges.preview('or_UkLWZg9DAJ', {
       *   actions: [{ kind: 'update_item', line_item_id: 'li_UkLWZg9DAJ', quantity: 3 }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/preview-an-order-change | API reference}
       */
      preview: (
        orderId: string,
        params: OrderChangePreviewParams,
        options?: RequestOptions,
      ): Promise<OrderChangePreview> =>
        this.request<OrderChangePreview>('POST', `/orders/${orderId}/order_changes/preview`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const orderChange = await client.orders.orderChanges.confirm('or_UkLWZg9DAJ', 'ordchg_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/confirm-an-order-change | API reference}
       */
      confirm: (orderId: string, id: string, options?: RequestOptions): Promise<OrderChange> =>
        this.request<OrderChange>(
          'PATCH',
          `/orders/${orderId}/order_changes/${id}/confirm`,
          options,
        ),

      /**
       * @example
       * ```ts
       * const orderChange = await client.orders.orderChanges.cancel('or_UkLWZg9DAJ', 'ordchg_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/cancel-an-order-change | API reference}
       */
      cancel: (orderId: string, id: string, options?: RequestOptions): Promise<OrderChange> =>
        this.request<OrderChange>(
          'PATCH',
          `/orders/${orderId}/order_changes/${id}/cancel`,
          options,
        ),
    },

    /**
     * The order's invoices, receipts and credit notes. `create` records one
     * issued in another system: upload the PDF with `files.upload()`
     * (`visibility: 'private'`) and send its `signed_id`. Read, download,
     * resend and delete one through `client.invoices`.
     */
    invoices: {
      /**
       * @example
       * ```ts
       * const { data: invoices } = await client.orders.invoices.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/list-an-orders-invoices | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<InvoiceFilters, InvoiceSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Invoice>> =>
        this.request<PaginatedResponse<Invoice>>('GET', `/orders/${orderId}/invoices`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/upload-an-invoice | API reference}
       */
      create: (
        orderId: string,
        params: InvoiceCreateParams,
        options?: RequestOptions,
      ): Promise<Invoice> =>
        this.request<Invoice>('POST', `/orders/${orderId}/invoices`, { ...options, body: params }),

      /**
       * Issues the document from the order: numbered from the business
       * entity's series, with a PDF Spree renders. Without a `kind` it is an
       * invoice for a business buyer, otherwise a receipt.
       *
       * @example
       * ```ts
       * // A receipt or an invoice, by buyer type
       * const invoice = await client.orders.invoices.generate('or_UkLWZg9DAJ')
       *
       * // A credit note for part of the order
       * const creditNote = await client.orders.invoices.generate('or_UkLWZg9DAJ', {
       *   kind: 'credit_note',
       *   amount: '25.00',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/generate-an-invoice | API reference}
       */
      generate: (
        orderId: string,
        params?: InvoiceGenerateParams,
        options?: RequestOptions,
      ): Promise<Invoice> =>
        this.request<Invoice>('POST', `/orders/${orderId}/invoices/generate`, {
          ...options,
          body: params ?? {},
        }),
    },

    /** The buyer's requests for an invoice on this order. Fulfilled by adding an invoice. */
    invoiceRequests: {
      /**
       * @example
       * ```ts
       * const { data: requests } = await client.orders.invoiceRequests.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/list-the-buyers-invoice-requests | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<InvoiceRequestFilters, InvoiceRequestSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<InvoiceRequest>> =>
        this.request<PaginatedResponse<InvoiceRequest>>(
          'GET',
          `/orders/${orderId}/invoice_requests`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),
    },

    /**
     * Other paperwork on the order, private to staff unless
     * `customer_visible` is set. Download from each document's `download_url`.
     */
    documents: {
      /**
       * @example
       * ```ts
       * const { data: documents } = await client.orders.documents.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/order-documents/list-an-orders-documents | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<OrderDocument>> =>
        this.request<PaginatedResponse<OrderDocument>>('GET', `/orders/${orderId}/documents`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/order-documents/upload-an-order-document | API reference}
       */
      create: (
        orderId: string,
        params: OrderDocumentCreateParams,
        options?: RequestOptions,
      ): Promise<OrderDocument> =>
        this.request<OrderDocument>('POST', `/orders/${orderId}/documents`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const document = await client.orders.documents.update('or_UkLWZg9DAJ', 'odoc_UkLWZg9DAJ', {
       *   customer_visible: true,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/order-documents/update-an-order-document | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: OrderDocumentUpdateParams,
        options?: RequestOptions,
      ): Promise<OrderDocument> =>
        this.request<OrderDocument>('PATCH', `/orders/${orderId}/documents/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.orders.documents.delete('or_UkLWZg9DAJ', 'odoc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/order-documents/delete-an-order-document | API reference}
       */
      delete: (orderId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/documents/${id}`, options),
    },

    taxLines: {
      /**
       * @example
       * ```ts
       * const { data: taxLines } = await client.orders.taxLines.list('or_abc123')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-tax-lines | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<TaxLineFilters, TaxLineSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<TaxLine>> =>
        this.request<PaginatedResponse<TaxLine>>('GET', `/orders/${orderId}/tax_lines`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      get: (orderId: string, id: string, options?: RequestOptions): Promise<TaxLine> =>
        this.request<TaxLine>('GET', `/orders/${orderId}/tax_lines/${id}`, options),
    },

    discounts: {
      /**
       * @example
       * ```ts
       * const { data: discounts } = await client.orders.discounts.list('or_abc123')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-discounts | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<DiscountFilters, DiscountSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Discount>> =>
        this.request<PaginatedResponse<Discount>>('GET', `/orders/${orderId}/discounts`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      get: (orderId: string, id: string, options?: RequestOptions): Promise<Discount> =>
        this.request<Discount>('GET', `/orders/${orderId}/discounts/${id}`, options),

      /**
       * Creates a manual discount. With `line_item_id` a single row is
       * created; without it the value is distributed across line items
       * (largest remainder). Works on completed orders.
       *
       * @example
       * ```ts
       * // Line-item discount; omit line_item_id to distribute across the order.
       * const { data: discounts } = await client.orders.discounts.create('or_abc123', {
       *   label: 'Customer appeasement',
       *   value: '10',
       *   value_type: 'flat',
       *   line_item_id: 'item_abc123',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/create-manual-discount | API reference}
       */
      create: (
        orderId: string,
        params: DiscountCreateParams,
        options?: RequestOptions,
      ): Promise<{ data: Discount[] }> =>
        this.request<{ data: Discount[] }>('POST', `/orders/${orderId}/discounts`, {
          ...options,
          body: params,
        }),

      /**
       * Manual rows only — promotion-sourced rows respond 422 (`discount_not_editable`).
       *
       * @example
       * ```ts
       * const discount = await client.orders.discounts.update('or_UkLWZg9DAJ', 'disc_UkLWZg9DAJ', {
       *   label: 'Customer appeasement',
       *   amount: '15.00',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/update-manual-discount | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: DiscountUpdateParams,
        options?: RequestOptions,
      ): Promise<Discount> =>
        this.request<Discount>('PATCH', `/orders/${orderId}/discounts/${id}`, {
          ...options,
          body: params,
        }),

      /** Manual rows only — promotion-sourced rows respond 422 (`discount_not_editable`). */
      delete: (orderId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/discounts/${id}`, options),
    },

    /**
     * Discount codes on a draft order — same pending semantics as the
     * storefront cart endpoint (a real-but-not-yet-eligible code is stored
     * and activates on recalculation). Completed orders respond 422
     * (`discount_not_editable`); use manual discounts instead.
     */
    discountCodes: {
      /**
       * @example
       * ```ts
       * const order = await client.orders.discountCodes.create('or_UkLWZg9DAJ', {
       *   code: 'SUMMER20',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/apply-a-discount-code | API reference}
       */
      create: (
        orderId: string,
        params: DiscountCodeApplyParams,
        options?: RequestOptions,
      ): Promise<Order> =>
        this.request<Order>('POST', `/orders/${orderId}/discount_codes`, {
          ...options,
          body: params,
        }),

      /** `code` is the discount code string, not an ID. */
      delete: (orderId: string, code: string, options?: RequestOptions): Promise<Order> =>
        this.request<Order>(
          'DELETE',
          `/orders/${orderId}/discount_codes/${encodeURIComponent(code)}`,
          options,
        ),
    },

    fees: {
      /**
       * @example
       * ```ts
       * const { data: fees } = await client.orders.fees.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-fees | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<FeeFilters, FeeSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Fee>> =>
        this.request<PaginatedResponse<Fee>>('GET', `/orders/${orderId}/fees`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      get: (orderId: string, id: string, options?: RequestOptions): Promise<Fee> =>
        this.request<Fee>('GET', `/orders/${orderId}/fees/${id}`, options),

      /**
       * @example
       * ```ts
       * const fee = await client.orders.fees.create('or_abc123', {
       *   label: 'Gift wrap',
       *   amount: '4.00',
       *   kind: 'gift_wrap',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/create-fee | API reference}
       */
      create: (orderId: string, params: FeeCreateParams, options?: RequestOptions): Promise<Fee> =>
        this.request<Fee>('POST', `/orders/${orderId}/fees`, { ...options, body: params }),

      /**
       * @example
       * ```ts
       * const fee = await client.orders.fees.update('or_UkLWZg9DAJ', 'fee_UkLWZg9DAJ', {
       *   label: 'Gift wrap',
       *   amount: '5.00',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/update-fee | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: FeeUpdateParams,
        options?: RequestOptions,
      ): Promise<Fee> =>
        this.request<Fee>('PATCH', `/orders/${orderId}/fees/${id}`, { ...options, body: params }),

      delete: (orderId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/fees/${id}`, options),
    },

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.order),
  }

  // ============================================
  // Option Types
  // ============================================

  readonly optionTypes = {
    /**
     * @example
     * ```ts
     * const { data: optionTypes } = await client.optionTypes.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/option-types/list-option-types | API reference}
     */
    list: (
      params?: ListParams<OptionTypeFilters, OptionTypeSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<OptionType>> =>
      this.request<PaginatedResponse<OptionType>>('GET', '/option_types', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const optionType = await client.optionTypes.get('ot_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/option-types/get-an-option-type | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<OptionType> =>
      this.request<OptionType>('GET', `/option_types/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const optionType = await client.optionTypes.create({
     *   name: 'color',
     *   label: 'Color',
     *   option_values: [
     *     { name: 'red', label: 'Red' },
     *     { name: 'navy', label: 'Navy' },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/option-types/create-an-option-type | API reference}
     */
    create: (params: OptionTypeCreateParams, options?: RequestOptions): Promise<OptionType> =>
      this.request<OptionType>('POST', '/option_types', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const optionType = await client.optionTypes.update('ot_UkLWZg9DAJ', {
     *   label: 'Updated Label',
     *   option_values: [{ name: 'red', label: 'Crimson' }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/option-types/update-an-option-type | API reference}
     */
    update: (
      id: string,
      params: OptionTypeUpdateParams,
      options?: RequestOptions,
    ): Promise<OptionType> =>
      this.request<OptionType>('PATCH', `/option_types/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.optionTypes.delete('ot_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/option-types/delete-an-option-type | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/option_types/${id}`, options),

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.option_type),

    translations: this.parentScopedTranslations('/option_types'),

    optionValues: {
      /**
       * Adds one value without replacing the list, which `update` does.
       *
       * @example
       * ```ts
       * const optionValue = await client.optionTypes.optionValues.create('opt_UkLWZg9DAJ', {
       *   label: 'Navy blue',
       *   color_code: '#000080',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/option-types/add-an-option-value | API reference}
       */
      create: (
        optionTypeId: string,
        params: OptionValueCreateParams,
        options?: RequestOptions,
      ): Promise<OptionValue> =>
        this.request<OptionValue>('POST', `/option_types/${optionTypeId}/option_values`, {
          ...options,
          body: params,
        }),
    },
  }

  // ============================================
  // Payment Methods
  // ============================================

  readonly deliveryMethods = {
    /**
     * @example
     * ```ts
     * const { data: deliveryMethods } = await client.deliveryMethods.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/list-delivery-methods | API reference}
     */
    list: (
      params?: ListParams<DeliveryMethodFilters, DeliveryMethodSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DeliveryMethod>> =>
      this.request<PaginatedResponse<DeliveryMethod>>('GET', '/delivery_methods', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, options?: RequestOptions): Promise<DeliveryMethod> =>
      this.request<DeliveryMethod>('GET', `/delivery_methods/${id}`, options),

    /**
     * @example
     * ```ts
     * const deliveryMethod = await client.deliveryMethods.create({
     *   name: 'Express',
     *   storefront_visible: true,
     *   calculator: { type: 'flat_rate', preferences: { amount: '12.50' } },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/create-delivery-method | API reference}
     */
    create: (
      params: DeliveryMethodCreateParams,
      options?: RequestOptions,
    ): Promise<DeliveryMethod> =>
      this.request<DeliveryMethod>('POST', '/delivery_methods', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const deliveryMethod = await client.deliveryMethods.update('dm_UkLWZg9DAJ', {
     *   name: 'UPS Express',
     *   estimated_transit_business_days_min: 1,
     *   estimated_transit_business_days_max: 2,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/update-delivery-method | API reference}
     */
    update: (
      id: string,
      params: DeliveryMethodUpdateParams,
      options?: RequestOptions,
    ): Promise<DeliveryMethod> =>
      this.request<DeliveryMethod>('PATCH', `/delivery_methods/${id}`, {
        ...options,
        body: params,
      }),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/delivery_methods/${id}`, options),

    /**
     * Registered delivery calculator classes, each with the JSON Schema of its preferences.
     *
     * @example
     * ```ts
     * const { data: calculators } = await client.deliveryMethods.calculators()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/list-delivery-calculators | API reference}
     */
    calculators: (options?: RequestOptions): Promise<{ data: CalculatorType[] }> =>
      this.request<{ data: CalculatorType[] }>('GET', '/delivery_methods/calculators', options),

    /**
     * Registered fulfillment provider strategies plus the registered
     * fulfillment-type vocabulary (the strict set delivery methods and
     * product types validate against).
     */
    fulfillmentProviders: (
      options?: RequestOptions,
    ): Promise<{ data: FulfillmentProviderOption[] }> =>
      this.request<{ data: FulfillmentProviderOption[] }>(
        'GET',
        '/delivery_methods/fulfillment_providers',
        options,
      ),

    /** Rate providers available to this store, plus the default when none is chosen. */
    rateProviders: (
      options?: RequestOptions,
    ): Promise<{ data: DeliveryRateProviderOption[]; default: string }> =>
      this.request<{ data: DeliveryRateProviderOption[]; default: string }>(
        'GET',
        '/delivery_methods/rate_providers',
        options,
      ),

    /** Eligibility rules on a delivery method (item total / weight bounds, …). */
    rules: {
      /**
       * @example
       * ```ts
       * const { data: rules } = await client.deliveryMethods.rules.list('dm_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/list-delivery-method-rules | API reference}
       */
      list: (
        deliveryMethodId: string,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<DeliveryMethodRule>> =>
        this.request<PaginatedResponse<DeliveryMethodRule>>(
          'GET',
          `/delivery_methods/${deliveryMethodId}/rules`,
          options,
        ),

      /**
       * @example
       * ```ts
       * // Offer this method only on orders of 50.00 or more:
       * const rule = await client.deliveryMethods.rules.create('dm_UkLWZg9DAJ', {
       *   type: 'item_total_rule',
       *   preferences: { minimum_amount: '50.00' },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/create-a-delivery-method-rule | API reference}
       */
      create: (
        deliveryMethodId: string,
        params: DeliveryMethodRuleCreateParams,
        options?: RequestOptions,
      ): Promise<DeliveryMethodRule> =>
        this.request<DeliveryMethodRule>('POST', `/delivery_methods/${deliveryMethodId}/rules`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const rule = await client.deliveryMethods.rules.update('dm_UkLWZg9DAJ', 'dmrule_UkLWZg9DAJ', {
       *   active: false,
       *   preferences: { minimum_amount: '40.00', maximum_amount: '500.00' },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/update-a-delivery-method-rule | API reference}
       */
      update: (
        deliveryMethodId: string,
        id: string,
        params: DeliveryMethodRuleUpdateParams,
        options?: RequestOptions,
      ): Promise<DeliveryMethodRule> =>
        this.request<DeliveryMethodRule>(
          'PATCH',
          `/delivery_methods/${deliveryMethodId}/rules/${id}`,
          { ...options, body: params },
        ),

      delete: (deliveryMethodId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/delivery_methods/${deliveryMethodId}/rules/${id}`, options),
    },

    /** Registered rule kinds with preference schemas for building pickers. */
    ruleTypes: (
      options?: RequestOptions,
    ): Promise<{
      data: Array<{
        type: string
        name: string
        description: string
        schema: PreferenceSchema
        /** Association-backed config the rule accepts, e.g. `['product_ids']`. */
        association_fields: string[]
      }>
    }> =>
      this.request<{
        data: Array<{
          type: string
          name: string
          description: string
          schema: PreferenceSchema
          association_fields: string[]
        }>
      }>('GET', '/delivery_method_rules/types', options),
  }

  readonly deliveryProfiles = {
    /**
     * @example
     * ```ts
     * const profiles = await client.deliveryProfiles.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/list-delivery-profiles | API reference}
     */
    list: (
      params?: ListParams<DeliveryProfileFilters, DeliveryProfileSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DeliveryProfile>> =>
      this.request<PaginatedResponse<DeliveryProfile>>('GET', '/delivery_profiles', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, options?: RequestOptions): Promise<DeliveryProfile> =>
      this.request<DeliveryProfile>('GET', `/delivery_profiles/${id}`, options),

    /**
     * @example
     * ```ts
     * const profile = await client.deliveryProfiles.create({
     *   name: 'Oversized',
     *   stock_location_ids: ['sloc_86Rf07xd4z'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/create-a-delivery-profile | API reference}
     */
    create: (
      params: DeliveryProfileCreateParams,
      options?: RequestOptions,
    ): Promise<DeliveryProfile> =>
      this.request<DeliveryProfile>('POST', '/delivery_profiles', {
        ...options,
        body: params,
      }),

    /**
     * `stock_location_ids` replaces the profile's full location set.
     *
     * @example
     * ```ts
     * const profile = await client.deliveryProfiles.update('fp_86Rf07xd4z', {
     *   name: 'Oversized freight',
     *   stock_location_ids: [],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/update-a-delivery-profile | API reference}
     */
    update: (
      id: string,
      params: DeliveryProfileUpdateParams,
      options?: RequestOptions,
    ): Promise<DeliveryProfile> =>
      this.request<DeliveryProfile>('PATCH', `/delivery_profiles/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * The default profile and profiles still referenced by products cannot be deleted.
     *
     * @example
     * ```ts
     * await client.deliveryProfiles.delete('fp_86Rf07xd4z')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/delete-a-delivery-profile | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/delivery_profiles/${id}`, options),

    /** Registered profile kinds (shipping, digital, extension kinds). */
    kinds: (options?: RequestOptions): Promise<{ data: Array<{ kind: string }> }> =>
      this.request<{ data: Array<{ kind: string }> }>('GET', '/delivery_profiles/kinds', options),

    /** Origin groups partition a profile's fulfillment origins; its zones and methods each belong to one. */
    originGroups: {
      /**
       * @example
       * ```ts
       * const { data: originGroups } = await client.deliveryProfiles.originGroups.list('fp_86Rf07xd4z')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/list-origin-groups | API reference}
       */
      list: (
        deliveryProfileId: string,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<DeliveryOriginGroup>> =>
        this.request<PaginatedResponse<DeliveryOriginGroup>>(
          'GET',
          `/delivery_profiles/${deliveryProfileId}/origin_groups`,
          options,
        ),

      /**
       * @example
       * ```ts
       * const originGroup = await client.deliveryProfiles.originGroups.create('fp_86Rf07xd4z', {
       *   name: 'EU warehouse',
       *   stock_location_ids: ['sloc_86Rf07xd4z'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/create-an-origin-group | API reference}
       */
      create: (
        deliveryProfileId: string,
        params: DeliveryOriginGroupParams,
        options?: RequestOptions,
      ): Promise<DeliveryOriginGroup> =>
        this.request<DeliveryOriginGroup>(
          'POST',
          `/delivery_profiles/${deliveryProfileId}/origin_groups`,
          { ...options, body: params },
        ),

      update: (
        deliveryProfileId: string,
        id: string,
        params: DeliveryOriginGroupParams,
        options?: RequestOptions,
      ): Promise<DeliveryOriginGroup> =>
        this.request<DeliveryOriginGroup>(
          'PATCH',
          `/delivery_profiles/${deliveryProfileId}/origin_groups/${id}`,
          { ...options, body: params },
        ),

      /** The last group, or one still holding zones or methods, cannot be deleted. */
      delete: (deliveryProfileId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>(
          'DELETE',
          `/delivery_profiles/${deliveryProfileId}/origin_groups/${id}`,
          options,
        ),
    },
  }

  readonly trackingCarriers = {
    /**
     * Registered tracking carriers (Spree.tracking_carriers) a tracking
     * number can be pinned to — the source for carrier pickers. Extensions
     * that register carriers appear here without a client change.
     */
    list: (options?: RequestOptions): Promise<{ data: TrackingCarrierOption[] }> =>
      this.request<{ data: TrackingCarrierOption[] }>('GET', '/tracking_carriers', options),
  }

  readonly deliveryZones = {
    /**
     * @example
     * ```ts
     * const { data: deliveryZones } = await client.deliveryZones.list({ name_cont: 'US' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/list-delivery-zones | API reference}
     */
    list: (
      params?: ListParams<DeliveryZoneFilters, DeliveryZoneSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DeliveryZone>> =>
      this.request<PaginatedResponse<DeliveryZone>>('GET', '/delivery_zones', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /** Members are expand-gated; pass `{ expand: ['members'] }` to edit a zone. */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<DeliveryZone> =>
      this.request<DeliveryZone>('GET', `/delivery_zones/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const deliveryZone = await client.deliveryZones.create({
     *   name: 'US North-East',
     *   members: [
     *     { member_type: 'country', country_code: 'US' },
     *     { member_type: 'postal_code', country_code: 'US', postal_code_prefix: '10' },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/create-delivery-zone | API reference}
     */
    create: (params: DeliveryZoneCreateParams, options?: RequestOptions): Promise<DeliveryZone> =>
      this.request<DeliveryZone>('POST', '/delivery_zones', { ...options, body: params }),

    /**
     * `members` replaces the zone's full member set atomically.
     *
     * @example
     * ```ts
     * // `members` replaces the zone's full member set.
     * const deliveryZone = await client.deliveryZones.update('dz_UkLWZg9DAJ', {
     *   name: 'US East Coast',
     *   members: [
     *     {
     *       member_type: 'postal_code',
     *       country_code: 'US',
     *       postal_code_from: '10000',
     *       postal_code_to: '14999',
     *     },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/delivery-settings/update-delivery-zone | API reference}
     */
    update: (
      id: string,
      params: DeliveryZoneUpdateParams,
      options?: RequestOptions,
    ): Promise<DeliveryZone> =>
      this.request<DeliveryZone>('PATCH', `/delivery_zones/${id}`, { ...options, body: params }),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/delivery_zones/${id}`, options),
  }

  readonly packageTypes = {
    /**
     * @example
     * ```ts
     * const { data: packageTypes } = await client.packageTypes.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/package-types/list-package-types | API reference}
     */
    list: (
      params?: ListParams<PackageTypeFilters, PackageTypeSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<PackageType>> =>
      this.request<PaginatedResponse<PackageType>>('GET', '/package_types', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const packageType = await client.packageTypes.get('pkgtype_123')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/package-types/get-a-package-type | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<PackageType> =>
      this.request<PackageType>('GET', `/package_types/${id}`, options),

    /**
     * @example
     * ```ts
     * const carton = await client.packageTypes.create({
     *   name: 'Master carton',
     *   kind: 'carton',
     *   length: 40,
     *   width: 30,
     *   height: 25,
     *   dimensions_unit: 'cm',
     *   max_weight: 20,
     *   weight_unit: 'kg',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/package-types/create-a-package-type | API reference}
     */
    create: (params: PackageTypeCreateParams, options?: RequestOptions): Promise<PackageType> =>
      this.request<PackageType>('POST', '/package_types', { ...options, body: params }),

    /**
     * Setting `default` demotes whichever row was the store's box before.
     *
     * @example
     * ```ts
     * const carton = await client.packageTypes.update('pkgtype_123', {
     *   max_weight: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/package-types/update-a-package-type | API reference}
     */
    update: (
      id: string,
      params: PackageTypeUpdateParams,
      options?: RequestOptions,
    ): Promise<PackageType> =>
      this.request<PackageType>('PATCH', `/package_types/${id}`, { ...options, body: params }),

    /**
     * Refused while a variant is packed into it.
     *
     * @example
     * ```ts
     * await client.packageTypes.delete('pkgtype_123')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/package-types/delete-a-package-type | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/package_types/${id}`, options),
  }

  readonly paymentMethods = {
    /**
     * @example
     * ```ts
     * const { data: paymentMethods } = await client.paymentMethods.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/list-payment-methods | API reference}
     */
    list: (
      params?: ListParams<PaymentMethodFilters, PaymentMethodSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<PaymentMethod>> =>
      this.request<PaginatedResponse<PaymentMethod>>('GET', '/payment_methods', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const paymentMethod = await client.paymentMethods.get('pm_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/show-a-payment-method | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<PaymentMethod> =>
      this.request<PaymentMethod>('GET', `/payment_methods/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const paymentMethod = await client.paymentMethods.create({
     *   type: 'check',
     *   name: 'Bank transfer',
     *   description: 'Pay by bank transfer within 14 days.',
     *   active: true,
     *   storefront_visible: true,
     *   capture_method: 'manual',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/create-a-payment-method | API reference}
     */
    create: (params: PaymentMethodCreateParams, options?: RequestOptions): Promise<PaymentMethod> =>
      this.request<PaymentMethod>('POST', '/payment_methods', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const paymentMethod = await client.paymentMethods.update('pm_UkLWZg9DAJ', {
     *   name: 'Cheque',
     *   storefront_visible: false,
     *   position: 2,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/update-a-payment-method | API reference}
     */
    update: (
      id: string,
      params: PaymentMethodUpdateParams,
      options?: RequestOptions,
    ): Promise<PaymentMethod> =>
      this.request<PaymentMethod>('PATCH', `/payment_methods/${id}`, { ...options, body: params }),

    /**
     * Runs a test payment for AI agents in the provider's test mode. It creates
     * no order. A method that cannot run one answers `agent_payment_test_unsupported`.
     *
     * @example
     * ```ts
     * const result = await client.paymentMethods.testAgentPayment('pm_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/run-a-test-payment-for-ai-agents | API reference}
     */
    testAgentPayment: (id: string, options?: RequestOptions): Promise<AgentPaymentTestResult> =>
      this.request<AgentPaymentTestResult>(
        'POST',
        `/payment_methods/${id}/test_agent_payment`,
        options,
      ),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/payment_methods/${id}`, options),

    /**
     * @example
     * ```ts
     * const { data: types } = await client.paymentMethods.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/list-available-payment-provider-types | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: PaymentMethodType[] }> =>
      this.request<{ data: PaymentMethodType[] }>('GET', '/payment_methods/types', options),

    /** Conditions that decide whether a payment method is offered at storefront checkout. */
    rules: {
      /**
       * @example
       * ```ts
       * const { data: rules } = await client.paymentMethods.rules.list('pm_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/list-payment-method-rules | API reference}
       */
      list: (
        paymentMethodId: string,
        params?: ListParams<PaymentMethodRuleFilters, PaymentMethodRuleSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<PaymentMethodRule>> =>
        this.request<PaginatedResponse<PaymentMethodRule>>(
          'GET',
          `/payment_methods/${paymentMethodId}/rules`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      /**
       * @example
       * ```ts
       * // Offer this method only on orders of 5,000.00 USD or more:
       * const rule = await client.paymentMethods.rules.create('pm_UkLWZg9DAJ', {
       *   type: 'order_total_rule',
       *   preferences: { min_totals: { USD: '5000.00' } },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/create-a-payment-method-rule | API reference}
       */
      create: (
        paymentMethodId: string,
        params: PaymentMethodRuleCreateParams,
        options?: RequestOptions,
      ): Promise<PaymentMethodRule> =>
        this.request<PaymentMethodRule>('POST', `/payment_methods/${paymentMethodId}/rules`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const rule = await client.paymentMethods.rules.update('pm_UkLWZg9DAJ', 'pmrule_gbHJdmfrXB', {
       *   preferences: { channel_ids: ['ch_UkLWZg9DAJ'] },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/update-a-payment-method-rule | API reference}
       */
      update: (
        paymentMethodId: string,
        id: string,
        params: PaymentMethodRuleUpdateParams,
        options?: RequestOptions,
      ): Promise<PaymentMethodRule> =>
        this.request<PaymentMethodRule>(
          'PATCH',
          `/payment_methods/${paymentMethodId}/rules/${id}`,
          {
            ...options,
            body: params,
          },
        ),

      /**
       * @example
       * ```ts
       * await client.paymentMethods.rules.delete('pm_UkLWZg9DAJ', 'pmrule_gbHJdmfrXB')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/delete-a-payment-method-rule | API reference}
       */
      delete: (paymentMethodId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/payment_methods/${paymentMethodId}/rules/${id}`, options),
    },

    /**
     * Registered rule kinds with preference schemas for building pickers.
     *
     * @example
     * ```ts
     * const { data: ruleTypes } = await client.paymentMethods.ruleTypes()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/payment-methods/list-available-payment-method-rule-types | API reference}
     */
    ruleTypes: (
      options?: RequestOptions,
    ): Promise<{
      data: Array<{ type: string; label: string; description: string; schema: PreferenceSchema }>
    }> =>
      this.request<{
        data: Array<{ type: string; label: string; description: string; schema: PreferenceSchema }>
      }>('GET', '/payment_method_rules/types', options),
  }

  // ============================================
  // Integrations (admin-only — provider credentials per store)
  // ============================================

  readonly integrations = {
    /**
     * @example
     * ```ts
     * const { data: integrations } = await client.integrations.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/integrations/list-integrations | API reference}
     */
    list: (
      params?: ListParams<IntegrationFilters, IntegrationSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Integration>> =>
      this.request<PaginatedResponse<Integration>>('GET', '/integrations', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, options?: RequestOptions): Promise<Integration> =>
      this.request<Integration>('GET', `/integrations/${id}`, options),

    /**
     * @example
     * ```ts
     * const integration = await client.integrations.create({
     *   type: 'carrier',
     *   preferences: { api_key: 'sk-secret', account_number: '42' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/integrations/connect-integration | API reference}
     */
    create: (params: IntegrationCreateParams, options?: RequestOptions): Promise<Integration> =>
      this.request<Integration>('POST', '/integrations', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const integration = await client.integrations.update('int_UkLWZg9DAJ', {
     *   active: true,
     *   preferences: { account_number: 'demo-0001' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/integrations/update-integration | API reference}
     */
    update: (
      id: string,
      params: IntegrationUpdateParams,
      options?: RequestOptions,
    ): Promise<Integration> =>
      this.request<Integration>('PATCH', `/integrations/${id}`, { ...options, body: params }),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/integrations/${id}`, options),

    /**
     * Registered integration types with schemas and per-store connected state.
     *
     * @example
     * ```ts
     * const { data: integrationTypes } = await client.integrations.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/integrations/list-integration-types | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: IntegrationTypeDefinition[] }> =>
      this.request<{ data: IntegrationTypeDefinition[] }>('GET', '/integrations/types', options),

    /**
     * Live connection check; saves no settings, though a type with a call log records the check's calls.
     *
     * @example
     * ```ts
     * const result = await client.integrations.test('int_abc123')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/integrations/test-integration-connection | API reference}
     */
    test: (id: string, options?: RequestOptions): Promise<IntegrationConnectionResult> =>
      this.request<IntegrationConnectionResult>('POST', `/integrations/${id}/test`, options),

    /**
     * The calls an integration recorded to its service, newest first, and one
     * call with its request and response. Calls are recorded only while its
     * type has `call_log: true` and its logging is on.
     */
    logs: {
      /**
       * A page of calls, without their bodies.
       *
       * @example
       * ```ts
       * const { data: logs } = await client.integrations.logs.list('int_UkLWZg9DAJ', {
       *   failed: true,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/integrations/list-integration-call-logs | API reference}
       */
      list: (
        id: string,
        params?: ListParams<IntegrationLogFilters, IntegrationLogSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<IntegrationLog>> =>
        this.request<PaginatedResponse<IntegrationLog>>('GET', `/integrations/${id}/logs`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * One call; its request and response only when the caller holds the permission the integration names for them.
       *
       * @example
       * ```ts
       * const log = await client.integrations.logs.get('int_UkLWZg9DAJ', 'intlog_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/integrations/get-an-integration-call-log | API reference}
       */
      get: (id: string, logId: string, options?: RequestOptions): Promise<IntegrationLog> =>
        this.request<IntegrationLog>('GET', `/integrations/${id}/logs/${logId}`, options),
    },
  }

  // ============================================
  // Price Lists (admin-only — wholesale, regional, volume pricing)
  // ============================================

  /**
   * CRUD plus lifecycle (`activate` / `deactivate`) for `Spree::PriceList`.
   * Membership (`product_ids: [...]`), rules (`rules: [...]`), and per-row
   * price overrides (`prices: [...]`) all ride along on the normal
   * `update` payload — one PATCH saves the entire editor. The
   * spreadsheet's initial render data is fetched via
   * `prices.list({ price_list_id_eq: …, currency_eq: … })`. Price lists
   * are admin-only; the storefront only ever sees the resolved price
   * (see `PriceSerializer#price_list_id`).
   */
  readonly priceLists = {
    /**
     * @example
     * ```ts
     * const { data: priceLists } = await client.priceLists.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/list-price-lists | API reference}
     */
    list: (
      params?: ListParams<PriceListFilters, PriceListSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<PriceList>> =>
      this.request<PaginatedResponse<PriceList>>('GET', '/price_lists', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const priceList = await client.priceLists.get('pl_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/get-a-price-list | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<PriceList> =>
      this.request<PriceList>('GET', `/price_lists/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // Server-to-server one-shot create. Ship the rules that gate the list
     * // and the exact per-variant prices in a single request — variants in
     * // `prices` implicitly become part of the list (upserted on the unique
     * // key `(variant_id, currency, price_list_id)`). Curating whole products
     * // goes through `client.priceLists.products` instead.
     * const priceList = await client.priceLists.create({
     *   name: 'EU wholesale',
     *   description: 'Tiered pricing for verified B2B customers',
     *   match_policy: 'all',
     *   starts_at: '2026-06-01T00:00:00Z',
     *   ends_at: '2026-09-01T00:00:00Z',
     *   rules: [
     *     {
     *       type: 'customer_group_rule',
     *       preferences: { customer_group_ids: ['cg_aBc123'] },
     *     },
     *     {
     *       type: 'volume_rule',
     *       preferences: { min_quantity: 10 },
     *     },
     *   ],
     *   prices: [
     *     {
     *       variant_id: 'variant_xY9',
     *       currency: 'USD',
     *       amount: '19.99',
     *       compare_at_amount: '24.99',
     *     },
     *     {
     *       variant_id: 'variant_aB7',
     *       currency: 'USD',
     *       amount: '21.99',
     *     },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/create-a-price-list | API reference}
     */
    create: (params: PriceListCreateParams, options?: RequestOptions): Promise<PriceList> =>
      this.request<PriceList>('POST', '/price_lists', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const priceList = await client.priceLists.update('pl_xxx', {
     *   name: 'Wholesale (Q3)',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/update-a-price-list | API reference}
     */
    update: (
      id: string,
      params: PriceListUpdateParams,
      options?: RequestOptions,
    ): Promise<PriceList> =>
      this.request<PriceList>('PATCH', `/price_lists/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.priceLists.delete('pl_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/delete-a-price-list | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/price_lists/${id}`, options),

    /** draft|inactive → active (or → scheduled if `starts_at` is in the future). */
    /** Which products the list prices — the same nested surface categories,
     * collections and catalogs expose. Adding materializes placeholder
     * prices per variant × currency; removing hard-deletes the rows. */
    products: this.productMembership<PriceListProduct>('/price_lists'),

    /**
     * @example
     * ```ts
     * const priceList = await client.priceLists.activate('pl_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/activate-a-price-list | API reference}
     */
    activate: (id: string, options?: RequestOptions): Promise<PriceList> =>
      this.request<PriceList>('PATCH', `/price_lists/${id}/activate`, options),

    /**
     * active|scheduled → inactive.
     *
     * @example
     * ```ts
     * const priceList = await client.priceLists.deactivate('pl_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/deactivate-a-price-list | API reference}
     */
    deactivate: (id: string, options?: RequestOptions): Promise<PriceList> =>
      this.request<PriceList>('PATCH', `/price_lists/${id}/deactivate`, options),

    /**
     * Returns `[{ type, label, description, schema }]` for
     * every registered subclass in `Spree.pricing.rules`. Used to build
     * the "Add rule" picker + render a generic preferences form per
     * subclass. Rules themselves are not a separate REST resource —
     * the SPA ships them inline on the list's `update` payload.
     */
    ruleTypes: (options?: RequestOptions): Promise<{ data: ResourceTypeDefinition[] }> =>
      this.request<{ data: ResourceTypeDefinition[] }>(
        'GET',
        '/price_lists/price_rule_types',
        options,
      ),
  }

  // ============================================
  // Prices (generic — base prices AND price-list overrides)
  // ============================================

  /**
   * CRUD + bulk endpoints for `Spree::Price`. One resource covers both
   * base prices (`price_list_id: null`) and price-list overrides
   * (`price_list_id: pl_…`). The spreadsheet UI for a price list uses
   * `list({ price_list_id_eq, currency_eq, page, limit })` for the
   * paginated read and `bulkUpsert(...)` for the save.
   */
  readonly prices = {
    /**
     * @example
     * ```ts
     * const { data: prices } = await client.prices.list({
     *   price_list_id_eq: 'pl_xxx',
     *   currency_eq: 'USD',
     *   expand: ['variant'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/list-prices | API reference}
     */
    list: (
      params?: ListParams<PriceFilters, PriceSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Price>> =>
      this.request<PaginatedResponse<Price>>('GET', '/prices', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const price = await client.prices.get('price_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/get-a-price | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Price> =>
      this.request<Price>('GET', `/prices/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const price = await client.prices.create({
     *   variant_id: 'variant_xxx',
     *   currency: 'USD',
     *   amount: '19.99',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/create-a-price | API reference}
     */
    create: (params: PriceCreateParams, options?: RequestOptions): Promise<Price> =>
      this.request<Price>('POST', '/prices', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const price = await client.prices.update('price_xxx', {
     *   amount: '12.34',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/update-a-price | API reference}
     */
    update: (id: string, params: PriceUpdateParams, options?: RequestOptions): Promise<Price> =>
      this.request<Price>('PATCH', `/prices/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.prices.delete('price_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/delete-a-price | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/prices/${id}`, options),

    /**
     * One SQL round trip via `upsert_all` — model callbacks (PriceHistory,
     * after_save hooks) are bypassed for speed. Caller is responsible
     * for shipping sane values. Response is just `{ price_count }`: the
     * number of rows the DB touched.
     *
     * @example
     * ```ts
     * const { price_count } = await client.prices.bulkUpsert({
     *   prices: [
     *     {
     *       variant_id: 'variant_xxx',
     *       currency: 'USD',
     *       price_list_id: 'pl_xxx',
     *       amount: '11.11',
     *     },
     *     {
     *       variant_id: 'variant_yyy',
     *       currency: 'USD',
     *       price_list_id: 'pl_xxx',
     *       amount: '22.22',
     *     },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/bulk-upsert-prices | API reference}
     */
    bulkUpsert: (
      params: PriceBulkUpsertParams,
      options?: RequestOptions,
    ): Promise<{ price_count: number }> =>
      this.request('POST', '/prices/bulk_upsert', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const { price_count } = await client.prices.bulkDestroy({
     *   ids: ['price_xxx', 'price_yyy'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/pricing/bulk-delete-prices | API reference}
     */
    bulkDestroy: (
      params: PriceBulkDestroyParams,
      options?: RequestOptions,
    ): Promise<{ price_count: number }> =>
      this.request('DELETE', '/prices/bulk_destroy', { ...options, body: params }),
  }

  // ============================================
  // Promotions (with nested actions, rules, coupon codes)
  // ============================================

  readonly promotions = {
    /**
     * @example
     * ```ts
     * const { data: promotions } = await client.promotions.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/list-promotions | API reference}
     */
    list: (
      params?: ListParams<PromotionFilters, PromotionSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Promotion>> =>
      this.request<PaginatedResponse<Promotion>>('GET', '/promotions', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const promotion = await client.promotions.get('promo_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/show-a-promotion | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Promotion> =>
      this.request<Promotion>('GET', `/promotions/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // Single coupon code, no rules/actions
     * const promotion = await client.promotions.create({
     *   name: 'Black Friday',
     *   code: 'BLACKFRIDAY',
     *   starts_at: '2026-11-29T00:00:00Z',
     *   expires_at: '2026-12-01T00:00:00Z',
     * })
     *
     * // One-shot: promotion + rules + actions in a single request
     * const blackFriday = await client.promotions.create({
     *   name: 'Black Friday',
     *   code: 'BLACKFRIDAY',
     *   kind: 'coupon_code',
     *   starts_at: '2026-11-29T00:00:00Z',
     *   expires_at: '2026-12-01T00:00:00Z',
     *   match_policy: 'all',
     *   rules: [
     *     {
     *       type: 'currency',
     *       preferences: { currency: 'USD' },
     *     },
     *     {
     *       type: 'item_total',
     *       preferences: { amount_min: '100.00', operator_min: 'gte' },
     *     },
     *     {
     *       type: 'product',
     *       preferences: { match_policy: 'any' },
     *       product_ids: ['prod_abc123', 'prod_def456'],
     *     },
     *   ],
     *   actions: [
     *     {
     *       type: 'create_item_adjustments',
     *       calculator: {
     *         type: 'percent_on_line_item',
     *         preferences: { percent: '25' },
     *       },
     *     },
     *     { type: 'free_shipping' },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/create-a-promotion | API reference}
     */
    create: (params: PromotionCreateParams, options?: RequestOptions): Promise<Promotion> =>
      this.request<Promotion>('POST', '/promotions', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // Basic field update
     * await client.promotions.update(promotionId, {
     *   description: 'Updated description',
     * })
     *
     * // One-shot: rewrite rules + actions in a single request
     * await client.promotions.update(promotionId, {
     *   name: 'Holiday Sale',
     *   rules: [
     *     // Update an existing rule by id — `preferences` overwrite the prior set
     *     {
     *       id: 'prorule_existing',
     *       type: 'currency',
     *       preferences: { currency: 'EUR' },
     *     },
     *     // Add a new rule
     *     {
     *       type: 'item_total',
     *       preferences: { amount_min: '50.00', operator_min: 'gte' },
     *     },
     *   ],
     *   actions: [
     *     // Swap calculator type on an existing action
     *     {
     *       id: 'proaction_existing',
     *       type: 'create_item_adjustments',
     *       calculator: {
     *         type: 'percent_on_line_item',
     *         preferences: { percent: '15' },
     *       },
     *     },
     *   ],
     * })
     *
     * // Remove all rules/actions
     * await client.promotions.update(promotionId, {
     *   rules: [],
     *   actions: [],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/update-a-promotion | API reference}
     */
    update: (
      id: string,
      params: PromotionUpdateParams,
      options?: RequestOptions,
    ): Promise<Promotion> =>
      this.request<Promotion>('PATCH', `/promotions/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.promotions.delete('promo_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/delete-a-promotion | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/promotions/${id}`, options),

    actions: {
      /**
       * @example
       * ```ts
       * const { data: actions } = await client.promotions.actions.list('promo_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/list-actions-for-a-promotion | API reference}
       */
      list: (
        promotionId: string,
        params?: ListParams<PromotionActionFilters, PromotionActionSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<PromotionAction>> =>
        this.request<PaginatedResponse<PromotionAction>>(
          'GET',
          `/promotions/${promotionId}/promotion_actions`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (promotionId: string, id: string, options?: RequestOptions): Promise<PromotionAction> =>
        this.request<PromotionAction>(
          'GET',
          `/promotions/${promotionId}/promotion_actions/${id}`,
          options,
        ),

      /**
       * @example
       * ```ts
       * const action = await client.promotions.actions.create('promo_UkLWZg9DAJ', {
       *   type: 'free_shipping',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/create-an-action-on-a-promotion | API reference}
       */
      create: (
        promotionId: string,
        params: PromotionActionCreateParams,
        options?: RequestOptions,
      ): Promise<PromotionAction> =>
        this.request<PromotionAction>('POST', `/promotions/${promotionId}/promotion_actions`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const action = await client.promotions.actions.update('promo_UkLWZg9DAJ', 'pact_k5nR8xLqPz', {
       *   calculator: { type: 'percent_on_line_item', preferences: { percent: '15' } },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/update-an-action-on-a-promotion | API reference}
       */
      update: (
        promotionId: string,
        id: string,
        params: PromotionActionUpdateParams,
        options?: RequestOptions,
      ): Promise<PromotionAction> =>
        this.request<PromotionAction>(
          'PATCH',
          `/promotions/${promotionId}/promotion_actions/${id}`,
          { ...options, body: params },
        ),

      /**
       * @example
       * ```ts
       * await client.promotions.actions.delete('promo_UkLWZg9DAJ', 'promoact_k5nR8xLq')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/delete-an-action-from-a-promotion | API reference}
       */
      delete: (promotionId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/promotions/${promotionId}/promotion_actions/${id}`, options),
    },

    rules: {
      /**
       * @example
       * ```ts
       * const { data: rules } = await client.promotions.rules.list('promo_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/list-rules-for-a-promotion | API reference}
       */
      list: (
        promotionId: string,
        params?: ListParams<PromotionRuleFilters, PromotionRuleSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<PromotionRule>> =>
        this.request<PaginatedResponse<PromotionRule>>(
          'GET',
          `/promotions/${promotionId}/promotion_rules`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (promotionId: string, id: string, options?: RequestOptions): Promise<PromotionRule> =>
        this.request<PromotionRule>(
          'GET',
          `/promotions/${promotionId}/promotion_rules/${id}`,
          options,
        ),

      /**
       * @example
       * ```ts
       * const rule = await client.promotions.rules.create('promo_UkLWZg9DAJ', {
       *   type: 'currency',
       *   preferences: { currency: 'EUR' },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/create-a-rule-on-a-promotion | API reference}
       */
      create: (
        promotionId: string,
        params: PromotionRuleCreateParams,
        options?: RequestOptions,
      ): Promise<PromotionRule> =>
        this.request<PromotionRule>('POST', `/promotions/${promotionId}/promotion_rules`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const rule = await client.promotions.rules.update('promo_UkLWZg9DAJ', 'promorule_k5nR8xLq', {
       *   preferences: { currency: 'USD' },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/update-a-rules-preferences | API reference}
       */
      update: (
        promotionId: string,
        id: string,
        params: PromotionRuleUpdateParams,
        options?: RequestOptions,
      ): Promise<PromotionRule> =>
        this.request<PromotionRule>('PATCH', `/promotions/${promotionId}/promotion_rules/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.promotions.rules.delete('promo_UkLWZg9DAJ', 'promorule_k5nR8xLq')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/delete-a-rule-from-a-promotion | API reference}
       */
      delete: (promotionId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/promotions/${promotionId}/promotion_rules/${id}`, options),
    },

    couponCodes: {
      /**
       * @example
       * ```ts
       * const { data: coupons } = await client.promotions.couponCodes.list('promo_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/list-coupon-codes-for-a-promotion | API reference}
       */
      list: (
        promotionId: string,
        params?: ListParams<CouponCodeFilters, CouponCodeSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CouponCode>> =>
        this.request<PaginatedResponse<CouponCode>>(
          'GET',
          `/promotions/${promotionId}/coupon_codes`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (promotionId: string, id: string, options?: RequestOptions): Promise<CouponCode> =>
        this.request<CouponCode>('GET', `/promotions/${promotionId}/coupon_codes/${id}`, options),
    },
  }

  readonly promotionActions = {
    /**
     * @example
     * ```ts
     * const { data: actionTypes } = await client.promotionActions.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/list-available-promotion-action-types | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: ResourceTypeDefinition[] }> =>
      this.request<{ data: ResourceTypeDefinition[] }>('GET', '/promotion_actions/types', options),

    calculators: (
      type: string,
      options?: RequestOptions,
    ): Promise<{ data: PromotionActionCalculator[] }> =>
      this.request<{ data: PromotionActionCalculator[] }>('GET', '/promotion_actions/calculators', {
        ...options,
        params: { type },
      }),
  }

  readonly promotionRules = {
    /**
     * @example
     * ```ts
     * const { data: ruleTypes } = await client.promotionRules.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/promotions/list-available-promotion-rule-types | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: ResourceTypeDefinition[] }> =>
      this.request<{ data: ResourceTypeDefinition[] }>('GET', '/promotion_rules/types', options),
  }

  // ============================================
  // Tags
  // ============================================

  readonly tags = {
    /**
     * @example
     * ```ts
     * const { data: tags } = await client.tags.list({
     *   taggable_type: 'customer',
     *   q: 'vip',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/list-tags | API reference}
     */
    list: (
      /** `taggable_type` is the tagged resource's shorthand: `product`, `order` or `customer`. */
      params: { taggable_type: string; q?: string },
      options?: RequestOptions,
    ): Promise<{ data: Tag[] }> =>
      this.request<{ data: Tag[] }>('GET', '/tags', {
        ...options,
        params,
      }),
  }

  // ============================================
  // Customer groups
  // ============================================

  readonly customerGroups = {
    /**
     * @example
     * ```ts
     * const { data: groups } = await client.customerGroups.list({ page: 1, limit: 25 })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customer-groups/list-customer-groups | API reference}
     */
    list: (
      params?: ListParams<CustomerGroupFilters, CustomerGroupSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<CustomerGroup>> =>
      this.request<PaginatedResponse<CustomerGroup>>('GET', '/customer_groups', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * // Pass `expand: ['customers']` to embed the group's customers in the response
     * // — omit it for the much smaller index-payload shape.
     * const group = await client.customerGroups.get('cg_UkLWZg9DAJ', { expand: ['customers'] })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customer-groups/get-a-customer-group | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<CustomerGroup> =>
      this.request<CustomerGroup>('GET', `/customer_groups/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const group = await client.customerGroups.create({
     *   name: 'VIP customers',
     *   description: 'Top spenders, eligible for early access',
     *   customer_ids: ['cus_UkLWZg9DAJ', 'cus_QrLWXg9CAJ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customer-groups/create-a-customer-group | API reference}
     */
    create: (params: CustomerGroupCreateParams, options?: RequestOptions): Promise<CustomerGroup> =>
      this.request<CustomerGroup>('POST', '/customer_groups', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // `customer_ids` is a full-set update — the model reconciles the membership
     * // to match the array (adds new IDs, removes ones not present).
     * const group = await client.customerGroups.update('cg_UkLWZg9DAJ', {
     *   name: 'VIP customers (Q1)',
     *   customer_ids: ['cus_UkLWZg9DAJ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customer-groups/update-a-customer-group | API reference}
     */
    update: (
      id: string,
      params: CustomerGroupUpdateParams,
      options?: RequestOptions,
    ): Promise<CustomerGroup> =>
      this.request<CustomerGroup>('PATCH', `/customer_groups/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.customerGroups.delete('cg_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customer-groups/delete-a-customer-group | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/customer_groups/${id}`, options),
  }

  // ============================================
  // Marketplace sellers
  // ============================================

  /**
   * CRUD for `Spree::Seller`, plus the lifecycle actions. Status is never
   * writable through `update` — each transition is a workflow that also
   * sends mail and runs extension hooks, so moving a seller by hand would
   * skip all of it.
   */
  readonly sellers = {
    /**
     * @example
     * ```ts
     * // `sellable` is the one to read for "can this seller be bought from" — an
     * // approved seller who is away answers false.
     * const { data: sellers } = await client.sellers.list({ page: 1, limit: 25 })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-sellers | API reference}
     */
    list: (
      params?: ListParams<SellerFilters, SellerSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Seller>> =>
      this.request<PaginatedResponse<Seller>>('GET', '/sellers', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const seller = await client.sellers.get('sel_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/get-a-seller | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Seller> =>
      this.request<Seller>('GET', `/sellers/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // The seller starts as `pending` and has no team yet — invite someone to run
     * // it next.
     * const seller = await client.sellers.create({
     *   name: 'Northwind Books',
     *   contact_email: 'hi@northwind.example',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/create-a-seller | API reference}
     */
    create: (params: SellerCreateParams, options?: RequestOptions): Promise<Seller> =>
      this.request<Seller>('POST', '/sellers', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // `status` is not writable here: each move through the lifecycle is its own
     * // action, because each one does more than set a column.
     * const seller = await client.sellers.update('sel_UkLWZg9DAJ', {
     *   billing_email: 'billing@northwind.example',
     *   payouts_schedule_interval: 'weekly',
     *   minimum_payout_amount: '25.0',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/update-a-seller | API reference}
     */
    update: (id: string, params: SellerUpdateParams, options?: RequestOptions): Promise<Seller> =>
      this.request<Seller>('PATCH', `/sellers/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // Soft-deletes the seller. Their products stay in the catalog without a
     * // seller rather than being deleted with them.
     * await client.sellers.delete('sel_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/delete-a-seller | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/sellers/${id}`, options),

    /**
     * Opens the seller's team to someone; they join when they accept.
     *
     * @example
     * ```ts
     * // They join the seller's team when they accept, and can then sign in to the
     * // seller panel. Omit `role_id` for the seller's own admin role.
     * const seller = await client.sellers.invite('sel_UkLWZg9DAJ', {
     *   email: 'seller@northwind.example',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/invite-someone-to-run-a-seller | API reference}
     */
    invite: (id: string, params: SellerInviteParams, options?: RequestOptions): Promise<Seller> =>
      this.request<Seller>('POST', `/sellers/${id}/invite`, { ...options, body: params }),

    /**
     * Lets the seller trade — also the way back from suspended or rejected.
     * Refused while a required onboarding requirement is unmet, unless
     * `override_requirements` says the operator means it anyway.
     *
     * @example
     * ```ts
     * // Also the way back for a seller that was suspended or turned down — and it
     * // clears any holiday along with the suspension.
     * const seller = await client.sellers.approve('sel_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/approve-a-seller | API reference}
     */
    approve: (
      id: string,
      params?: SellerApproveParams,
      options?: RequestOptions,
    ): Promise<Seller> =>
      this.request<Seller>('PATCH', `/sellers/${id}/approve`, { ...options, body: params }),

    /** Where this seller stands against the marketplace's checklist. */
    onboarding: (id: string, options?: RequestOptions): Promise<SellerOnboarding> =>
      this.request<SellerOnboarding>('GET', `/sellers/${id}/onboarding`, options),

    /**
     * Sends a seller awaiting review back to onboarding, with a note.
     *
     * @example
     * ```ts
     * // The note tells the seller what to fix before they submit again.
     * const seller = await client.sellers.reopenOnboarding('sel_UkLWZg9DAJ', {
     *   note: 'Please upload a bank statement dated within the last 3 months.',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/send-a-seller-back-to-onboarding | API reference}
     */
    reopenOnboarding: (
      id: string,
      params?: SellerReopenOnboardingParams,
      options?: RequestOptions,
    ): Promise<Seller> =>
      this.request<Seller>('PATCH', `/sellers/${id}/reopen_onboarding`, {
        ...options,
        body: params,
      }),

    /**
     * Who runs this seller. The operator's view of what the seller panel
     * manages for itself — and the only way to repair a seller whose team has
     * locked itself out.
     */
    team: {
      list: (sellerId: string, options?: RequestOptions): Promise<{ data: SellerTeamMember[] }> =>
        this.request<{ data: SellerTeamMember[] }>('GET', `/sellers/${sellerId}/team`, options),

      /**
       * Replaces the roles a member holds on this seller.
       *
       * @example
       * ```ts
       * const member = await client.sellers.team.update('sel_UkLWZg9DAJ', 'admin_UkLWZg9DAJ', {
       *   role_ids: ['role_UkLWZg9DAJ'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/change-a-seller-members-roles | API reference}
       */
      update: (
        sellerId: string,
        id: string,
        params: SellerTeamMemberUpdateParams,
        options?: RequestOptions,
      ): Promise<SellerTeamMember> =>
        this.request<SellerTeamMember>('PATCH', `/sellers/${sellerId}/team/${id}`, {
          ...options,
          body: params,
        }),

      /** Revokes a member's access. */
      delete: (sellerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/sellers/${sellerId}/team/${id}`, options),
    },

    /** The roles this seller's team can hold, one per seller role plus any made for it alone. */
    roles: {
      /**
       * @example
       * ```ts
       * const { data: roles } = await client.sellers.roles.list('sel_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-a-sellers-roles | API reference}
       */
      list: (sellerId: string, options?: RequestOptions): Promise<{ data: Role[] }> =>
        this.request<{ data: Role[] }>('GET', `/sellers/${sellerId}/roles`, options),
    },

    /** Offers to join this seller that nobody has accepted yet. */
    invitations: {
      list: (sellerId: string, options?: RequestOptions): Promise<{ data: Invitation[] }> =>
        this.request<{ data: Invitation[] }>('GET', `/sellers/${sellerId}/invitations`, options),

      /**
       * Invites someone to the seller's team without changing the seller's status.
       *
       * @example
       * ```ts
       * // Adds someone to the seller's team without changing the seller's status.
       * const invitation = await client.sellers.invitations.create('sel_UkLWZg9DAJ', {
       *   email: 'teammate@northwind.example',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/invite-someone-to-a-seller-team | API reference}
       */
      create: (
        sellerId: string,
        params: SellerInvitationCreateParams,
        options?: RequestOptions,
      ): Promise<Invitation> =>
        this.request<Invitation>('POST', `/sellers/${sellerId}/invitations`, {
          ...options,
          body: params,
        }),

      /** Withdraws an offer. */
      delete: (sellerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/sellers/${sellerId}/invitations/${id}`, options),

      /**
       * Sends the email again; refused once the offer has lapsed.
       *
       * @example
       * ```ts
       * const invitation = await client.sellers.invitations.resend('seller_UkLWZg9DAJ', 'inv_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/resend-a-seller-invitation | API reference}
       */
      resend: (sellerId: string, id: string, options?: RequestOptions): Promise<Invitation> =>
        this.request<Invitation>('PATCH', `/sellers/${sellerId}/invitations/${id}/resend`, options),

      /** The link that joins the seller's team; needs write access to sellers. */
      acceptanceLink: (
        sellerId: string,
        id: string,
        options?: RequestOptions,
      ): Promise<InvitationAcceptanceLink> =>
        this.request<InvitationAcceptanceLink>(
          'GET',
          `/sellers/${sellerId}/invitations/${id}/acceptance_link`,
          options,
        ),
    },

    /** What this seller submitted about the requirements, and its decisions. */
    requirementSubmissions: {
      /**
       * @example
       * ```ts
       * const { data: submissions } = await client.sellers.requirementSubmissions.list('sel_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-a-sellers-requirement-submissions | API reference}
       */
      list: (
        sellerId: string,
        params?: ListParams<SellerRequirementSubmissionFilters, SellerRequirementSubmissionSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<SellerRequirementSubmission>> =>
        this.request<PaginatedResponse<SellerRequirementSubmission>>(
          'GET',
          `/sellers/${sellerId}/requirement_submissions`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (
        sellerId: string,
        id: string,
        options?: RequestOptions,
      ): Promise<SellerRequirementSubmission> =>
        this.request<SellerRequirementSubmission>(
          'GET',
          `/sellers/${sellerId}/requirement_submissions/${id}`,
          options,
        ),

      /**
       * @example
       * ```ts
       * const submission = await client.sellers.requirementSubmissions.accept(
       *   'sel_UkLWZg9DAJ',
       *   'selsub_UkLWZg9DAJ',
       *   { review_note: 'Licence verified with the issuing authority.' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/accept-a-sellers-submission | API reference}
       */
      accept: (
        sellerId: string,
        id: string,
        params?: SellerRequirementReviewParams,
        options?: RequestOptions,
      ): Promise<SellerRequirementSubmission> =>
        this.request<SellerRequirementSubmission>(
          'PATCH',
          `/sellers/${sellerId}/requirement_submissions/${id}/accept`,
          { ...options, body: params },
        ),

      /**
       * @example
       * ```ts
       * // The review note is sent back to the seller as the reason.
       * const submission = await client.sellers.requirementSubmissions.reject(
       *   'sel_UkLWZg9DAJ',
       *   'selsub_UkLWZg9DAJ',
       *   { review_note: 'The document has expired. Please upload a current one.' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/reject-a-sellers-submission | API reference}
       */
      reject: (
        sellerId: string,
        id: string,
        params?: SellerRequirementReviewParams,
        options?: RequestOptions,
      ): Promise<SellerRequirementSubmission> =>
        this.request<SellerRequirementSubmission>(
          'PATCH',
          `/sellers/${sellerId}/requirement_submissions/${id}/reject`,
          { ...options, body: params },
        ),

      /**
       * Excuses this seller from one requirement the store asks of everyone.
       *
       * @example
       * ```ts
       * // Excuses this seller from a requirement every other seller still has to meet.
       * const submission = await client.sellers.requirementSubmissions.waive('sel_UkLWZg9DAJ', {
       *   requirement_id: 'selreq_UkLWZg9DAJ',
       *   review_note: 'Registered charity, exempt from the business licence check.',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/waive-a-requirement-for-a-seller | API reference}
       */
      waive: (
        sellerId: string,
        params: SellerRequirementWaiveParams,
        options?: RequestOptions,
      ): Promise<SellerRequirementSubmission> =>
        this.request<SellerRequirementSubmission>(
          'POST',
          `/sellers/${sellerId}/requirement_submissions`,
          { ...options, body: params },
        ),
    },

    /**
     * @example
     * ```ts
     * // Stops a trading seller from selling. Their catalog and history stay, and
     * // approving reinstates them.
     * const seller = await client.sellers.suspend('sel_UkLWZg9DAJ', {
     *   reason: 'Counterfeit goods',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/suspend-a-seller | API reference}
     */
    suspend: (
      id: string,
      params?: SellerSuspendParams,
      options?: RequestOptions,
    ): Promise<Seller> =>
      this.request<Seller>('PATCH', `/sellers/${id}/suspend`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // For an applicant who never traded. A seller already selling is suspended
     * // instead.
     * const seller = await client.sellers.reject('sel_UkLWZg9DAJ', {
     *   reason: 'Incomplete paperwork',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/reject-a-seller | API reference}
     */
    reject: (id: string, params?: SellerRejectParams, options?: RequestOptions): Promise<Seller> =>
      this.request<Seller>('PATCH', `/sellers/${id}/reject`, { ...options, body: params }),

    /**
     * Where this seller stands, one row per currency: earned, paid, still
     * owed, and earnings the payout provider has not yet confirmed. `meta`
     * names the provider that pays the seller.
     *
     * @example
     * ```ts
     * // One row per currency: earned, paid, still owed, and not yet confirmed.
     * const { data: balances } = await client.sellers.balances('sel_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-a-sellers-balances | API reference}
     */
    balances: (id: string, options?: RequestOptions): Promise<SellerBalancesResponse> =>
      this.request<SellerBalancesResponse>('GET', `/sellers/${id}/balances`, options),

    /**
     * Settles this seller now, sweeping everything they are owed into a
     * payout per currency.
     *
     * What the `manual` payout interval means — the scheduled sweep skips
     * those sellers, leaving the operator to decide when. Also the way to pay
     * any seller early. Answers 422 when there is nothing to settle, and 409
     * when `payout_provider` names a provider the store no longer uses.
     *
     * `settle(id, options)` keeps working for callers that pass no params.
     *
     * @example
     * ```ts
     * // Pays out everything the seller is owed now, one payout per currency,
     * // as long as the store still uses the provider the operator confirmed.
     * const { data: payouts } = await client.sellers.settle('sel_UkLWZg9DAJ', {
     *   payout_provider: 'system',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/settle-a-seller | API reference}
     */
    settle: (
      id: string,
      params?: SellerSettleParams | RequestOptions,
      options?: RequestOptions,
    ): Promise<{ data: SellerPayout[] }> => {
      const { payout_provider, ...legacyOptions } = (params ?? {}) as SellerSettleParams &
        RequestOptions
      return this.request<{ data: SellerPayout[] }>('POST', `/sellers/${id}/payouts`, {
        ...legacyOptions,
        ...options,
        ...(payout_provider ? { body: { payout_provider } } : {}),
      })
    },

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.seller),
  }

  // ============================================
  // Seller onboarding requirements
  // ============================================

  /**
   * What this marketplace asks of a seller before it will let them trade.
   * Rows the operator composes from registered kinds — `types()` is what a
   * picker renders, and a marketplace's own kinds appear there as soon as
   * they are registered server-side.
   */
  readonly sellerRequirements = {
    /**
     * @example
     * ```ts
     * // The checklist in the order sellers work through it. `required` items block
     * // approval; the rest are shown as recommended.
     * const { data: sellerRequirements } = await client.sellerRequirements.list({ page: 1, limit: 25 })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/seller-requirements/list-seller-requirements | API reference}
     */
    list: (
      params?: ListParams<SellerRequirementFilters, SellerRequirementSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<SellerRequirement>> =>
      this.request<PaginatedResponse<SellerRequirement>>('GET', '/seller_requirements', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, options?: RequestOptions): Promise<SellerRequirement> =>
      this.request<SellerRequirement>('GET', `/seller_requirements/${id}`, options),

    /**
     * @example
     * ```ts
     * // Asks every seller for a business registration before they can be approved.
     * // The wording is yours — `document` is one of the open-ended kinds, so a store
     * // can add as many as it needs, each with its own instructions.
     * const sellerRequirement = await client.sellerRequirements.create({
     *   type: 'document',
     *   name: 'Business registration',
     *   description: 'A copy of your certificate of incorporation.',
     *   required: true,
     *   preferences: { accepted_content_types: ['application/pdf'] },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/seller-requirements/add-a-seller-requirement | API reference}
     */
    create: (
      params: SellerRequirementCreateParams,
      options?: RequestOptions,
    ): Promise<SellerRequirement> =>
      this.request<SellerRequirement>('POST', '/seller_requirements', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // Asks for three products instead of one. Sellers who already met the old
     * // number see this return to their checklist.
     * const sellerRequirement = await client.sellerRequirements.update('selreq_a1b2c3', {
     *   preferences: { minimum_count: 3 },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/seller-requirements/update-a-seller-requirement | API reference}
     */
    update: (
      id: string,
      params: SellerRequirementUpdateParams,
      options?: RequestOptions,
    ): Promise<SellerRequirement> =>
      this.request<SellerRequirement>('PATCH', `/seller_requirements/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * // Stops asking for this, and deletes what sellers submitted against it. To
     * // keep the record while pausing the ask, update it with `active: false`.
     * await client.sellerRequirements.delete('selreq_a1b2c3')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/seller-requirements/delete-a-seller-requirement | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/seller_requirements/${id}`, options),

    /**
     * The kinds an operator can add, with each one's configuration shape.
     *
     * @example
     * ```ts
     * // What you can ask for, and the configuration each kind takes. A kind your own
     * // code registers server-side shows up here too.
     * const { data: requirementTypes } = await client.sellerRequirements.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/seller-requirements/list-seller-requirement-kinds | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: SellerRequirementType[] }> =>
      this.request<{ data: SellerRequirementType[] }>('GET', '/seller_requirements/types', options),
  }

  // ============================================
  // Commissions (what the marketplace charges its sellers)
  // ============================================

  /**
   * CRUD for `Spree::CommissionRate`. Targeting rides the regular payload as
   * `rules: [...]` — the whole editor saves in one round-trip, and the server
   * replaces the rate's rules with exactly what it is sent.
   */
  readonly commissionRates = {
    /**
     * @example
     * ```ts
     * // Rates come back with their targeting attached. A rate holding no rules
     * // applies to every sale.
     * const { data: commissionRates } = await client.commissionRates.list({ page: 1, limit: 25 })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-rates/list-commission-rates | API reference}
     */
    list: (
      params?: ListParams<CommissionRateFilters, CommissionRateSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<CommissionRate>> =>
      this.request<PaginatedResponse<CommissionRate>>('GET', '/commission_rates', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const commissionRate = await client.commissionRates.get('crate_a1b2c3')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-rates/get-a-commission-rate | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<CommissionRate> =>
      this.request<CommissionRate>('GET', `/commission_rates/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // Charges this seller 12.5% of every sale, with VAT on the commission itself
     * // left to your tax settings. The rate lands at the top of the list, so it
     * // resolves ahead of anything more general already there.
     * const commissionRate = await client.commissionRates.create({
     *   name: 'Audio sellers',
     *   kind: 'percentage',
     *   value: '12.5',
     *   rules: [{ type: 'seller_rule', preferences: { seller_ids: ['sel_a1b2c3'] } }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-rates/create-a-commission-rate | API reference}
     */
    create: (
      params: CommissionRateCreateParams,
      options?: RequestOptions,
    ): Promise<CommissionRate> =>
      this.request<CommissionRate>('POST', '/commission_rates', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // `rules` is the rate's whole targeting — what you send replaces what it holds.
     * // `position` moves the rate: 1 is tried first, and the first match wins.
     * //
     * // Every rule has to hold, so this charges 15% only on camera sales worth 50 or
     * // more. Call ruleTypes() for the kinds this marketplace has.
     * const commissionRate = await client.commissionRates.update('crate_a1b2c3', {
     *   value: '15',
     *   position: 1,
     *   rules: [
     *     { type: 'category_rule', preferences: { category_ids: ['ctg_d4e5f6'] } },
     *     { type: 'item_total_rule', preferences: { min_amount: '50' } },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-rates/update-a-commission-rate | API reference}
     */
    update: (
      id: string,
      params: CommissionRateUpdateParams,
      options?: RequestOptions,
    ): Promise<CommissionRate> =>
      this.request<CommissionRate>('PATCH', `/commission_rates/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * // Commission already charged is unaffected — the lines keep their own snapshot.
     * await client.commissionRates.delete('crate_a1b2c3')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-rates/delete-a-commission-rate | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/commission_rates/${id}`, options),

    /**
     * Every registered rule kind with the schema describing its configuration,
     * so a client builds its editor from what the marketplace actually has
     * rather than a list hardcoded to match core's.
     *
     * @example
     * ```ts
     * // Each kind comes with the JSON Schema of its configuration.
     * const { data: ruleTypes } = await client.commissionRates.ruleTypes()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-rates/list-the-commission-rule-kinds | API reference}
     */
    ruleTypes: (options?: RequestOptions): Promise<{ data: CommissionRuleType[] }> =>
      this.request<{ data: CommissionRuleType[] }>('GET', '/commission_rates/rule_types', options),
  }

  /**
   * Read-only view of `Spree::CommissionLine` — what each sale actually earned
   * the marketplace, frozen when the order was placed. There is no write path:
   * correcting a charge is a reversal, not an edit.
   */
  readonly commissionLines = {
    /**
     * @example
     * ```ts
     * // `amount` is the fee and `tax_amount` is the VAT charged on that fee — two
     * // separate supplies, which is why they are not folded together.
     * const { data: commissionLines } = await client.commissionLines.list({ page: 1, limit: 25 })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-lines/list-commission-lines | API reference}
     */
    list: (
      params?: ListParams<CommissionLineFilters, CommissionLineSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<CommissionLine>> =>
      this.request<PaginatedResponse<CommissionLine>>('GET', '/commission_lines', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const commissionLine = await client.commissionLines.get('cline_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/commission-lines/get-a-commission-line | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<CommissionLine> =>
      this.request<CommissionLine>('GET', `/commission_lines/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  /**
   * `Spree::OrderGroup` — the checkout a split basket produced, and the
   * payments made against it. An order placed in one has no payments of its
   * own: its share of each of these is in its `payment_splits`.
   */
  readonly orderGroups = {
    /**
     * @example
     * ```ts
     * const { data: orderGroups } = await client.orderGroups.list({
     *   email_cont: 'jane@example.com',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-order-groups | API reference}
     */
    list: (
      params?: ListParams<OrderGroupFilters, OrderGroupSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<OrderGroup>> =>
      this.request<PaginatedResponse<OrderGroup>>('GET', '/order_groups', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      id: string,
      params?: { expand?: string[]; fields?: string[] },
      options?: RequestOptions,
    ): Promise<OrderGroup> =>
      this.request<OrderGroup>('GET', `/order_groups/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  // ============================================
  // Seller fund ledger
  // ============================================

  /**
   * Read-only view of `Spree::SellerTransfer` — what one order earned one
   * seller, credited when the goods went out. There is no write path: a
   * refund writes a reversal, which is another row rather than an edit.
   */
  readonly sellerTransfers = {
    /**
     * @example
     * ```ts
     * const { data: transfers } = await client.sellerTransfers.list({
     *   seller_name_cont: 'Acme',
     *   created_at_gteq: '2026-09-01',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-seller-transfers | API reference}
     */
    list: (
      params?: ListParams<SellerTransferFilters, SellerTransferSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<SellerTransfer>> =>
      this.request<PaginatedResponse<SellerTransfer>>('GET', '/seller_transfers', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<SellerTransfer> =>
      this.request<SellerTransfer>('GET', `/seller_transfers/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  /**
   * `Spree::SellerPayout` — one settlement to one seller. Created by the
   * sweep on that seller's own schedule rather than by a caller, so there is
   * no create or update. `complete` is what the built-in provider waits for:
   * the operator saying the bank transfer went out.
   */
  readonly sellerPayouts = {
    /**
     * @example
     * ```ts
     * const { data: payouts } = await client.sellerPayouts.list({
     *   period_end_gteq: '2026-09-01',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-seller-payouts | API reference}
     */
    list: (
      params?: ListParams<SellerPayoutFilters, SellerPayoutSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<SellerPayout>> =>
      this.request<PaginatedResponse<SellerPayout>>('GET', '/seller_payouts', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<SellerPayout> =>
      this.request<SellerPayout>('GET', `/seller_payouts/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // Records that the bank transfer went out.
     * const payout = await client.sellerPayouts.complete('vpo_UkLWZg9DAJ', {
     *   reference: 'BANK-TRF-20261012-0042',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/mark-a-payout-paid | API reference}
     */
    complete: (
      id: string,
      data?: SellerPayoutCompleteParams,
      options?: RequestOptions,
    ): Promise<SellerPayout> =>
      this.request<SellerPayout>('PATCH', `/seller_payouts/${id}/complete`, {
        ...options,
        body: data,
      }),

    /** Commission invoices the marketplace issued the seller for a payout. */
    invoices: {
      /**
       * @example
       * ```ts
       * const { data: invoices } = await client.sellerPayouts.invoices.list('vpo_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/list-a-payouts-commission-invoices | API reference}
       */
      list: (
        payoutId: string,
        params?: ListParams<InvoiceFilters, InvoiceSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Invoice>> =>
        this.request<PaginatedResponse<Invoice>>('GET', `/seller_payouts/${payoutId}/invoices`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/upload-a-commission-invoice | API reference}
       */
      create: (
        payoutId: string,
        params: InvoiceCreateParams,
        options?: RequestOptions,
      ): Promise<Invoice> =>
        this.request<Invoice>('POST', `/seller_payouts/${payoutId}/invoices`, {
          ...options,
          body: params,
        }),
    },
  }

  // ============================================
  // Gift cards (admin-issued)
  // ============================================

  /**
   * CRUD for `Spree::GiftCard`. The list endpoint never embeds `customer`,
   * `created_by`, or `orders` by default — pass `expand=customer,created_by`
   * to populate row chips, or `expand=orders` on a detail read to surface
   * the consuming orders.
   */
  readonly giftCards = {
    /**
     * @example
     * ```ts
     * const { data: giftCards } = await client.giftCards.list({
     *   page: 1,
     *   limit: 25,
     *   expand: ['customer', 'created_by'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/list-gift-cards | API reference}
     */
    list: (
      params?: ListParams<GiftCardFilters, GiftCardSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<GiftCard>> =>
      this.request<PaginatedResponse<GiftCard>>('GET', '/gift_cards', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const giftCard = await client.giftCards.get('gc_K3zr8x', {
     *   expand: ['customer', 'created_by', 'orders'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/get-a-gift-card | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<GiftCard> =>
      this.request<GiftCard>('GET', `/gift_cards/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const giftCard = await client.giftCards.create({
     *   amount: '25.00',
     *   currency: 'USD',
     *   expires_at: '2030-12-31',
     *   customer_id: 'cus_UkLWZg9DAJ',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/create-a-gift-card | API reference}
     */
    create: (params: GiftCardCreateParams, options?: RequestOptions): Promise<GiftCard> =>
      this.request<GiftCard>('POST', '/gift_cards', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const giftCard = await client.giftCards.update('gc_K3zr8x', {
     *   amount: '75.00',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/update-a-gift-card | API reference}
     */
    update: (
      id: string,
      params: GiftCardUpdateParams,
      options?: RequestOptions,
    ): Promise<GiftCard> =>
      this.request<GiftCard>('PATCH', `/gift_cards/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.giftCards.delete('gc_K3zr8x')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/delete-a-gift-card | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/gift_cards/${id}`, options),
  }

  // ============================================
  // Store credits, across all customers
  // ============================================

  /**
   * Read-only view of what the store owes in prepaid balances. Issuing,
   * editing and deleting a credit stays nested under the customer that holds
   * it (`client.customers.storeCredits`).
   *
   * The list's `meta.totals` carries the outstanding balance as one row per
   * currency, summed over the same filter the page used — so filtering by a
   * customer answers that customer's balance and no filter answers the
   * store's liability.
   */
  readonly storeCredits = {
    /**
     * @example
     * ```ts
     * const { data: storeCredits, meta } = await client.storeCredits.list({
     *   page: 1,
     *   limit: 25,
     *   outstanding: true,
     *   expand: ['customer', 'created_by'],
     * })
     *
     * // What the store still owes, one row per currency, over the same filter.
     * const outstanding = meta.totals
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/store-credits/list-store-credits | API reference}
     */
    list: (
      params?: ListParams<StoreCreditFilters, StoreCreditSort>,
      options?: RequestOptions,
    ): Promise<StoreCreditListResponse> =>
      this.request<StoreCreditListResponse>('GET', '/store_credits', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const storeCredit = await client.storeCredits.get('credit_abc123', {
     *   expand: ['customer', 'created_by'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/store-credits/retrieve-a-store-credit | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<StoreCredit> =>
      this.request<StoreCredit>('GET', `/store_credits/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /** The credit's ledger — how its balance got to where it is. */
    events: {
      /**
       * @example
       * ```ts
       * const { data: events } = await client.storeCredits.events.list('credit_abc123')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/store-credits/list-a-store-credits-ledger | API reference}
       */
      list: (
        storeCreditId: string,
        params?: ListParams<StoreCreditEventFilters, StoreCreditEventSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<StoreCreditEvent>> =>
        this.request<PaginatedResponse<StoreCreditEvent>>(
          'GET',
          `/store_credits/${storeCreditId}/events`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),
    },
  }

  // ============================================
  // Post-sale, across all orders (read-only — creating any of these needs an
  // order, so writes live on client.orders.{returns,exchanges,claims})
  // ============================================

  /**
   * Every invoice, receipt and credit note in the store, uploaded or
   * generated. Created under the order (`client.orders.invoices`) or seller
   * payout (`client.sellerPayouts.invoices`) it belongs to. An invoice is never
   * edited; `delete` works only on an upload the buyer has not been sent.
   */
  readonly invoices = {
    /**
     * @example
     * ```ts
     * const { data: invoices } = await client.invoices.list({ kind_eq: 'invoice' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/list-invoices | API reference}
     */
    list: (
      params?: ListParams<InvoiceFilters, InvoiceSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Invoice>> =>
      this.request<PaginatedResponse<Invoice>>('GET', '/invoices', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const invoice = await client.invoices.get('invc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/get-an-invoice | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Invoice> =>
      this.request<Invoice>('GET', `/invoices/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * Records what an invoicing or e-invoicing integration learned about an
     * issued invoice: its id in that system under `external_references`, and
     * anything else in `metadata`. The invoice itself never changes.
     *
     * @example
     * ```ts
     * const invoice = await client.invoices.update('invc_UkLWZg9DAJ', {
     *   external_references: { ksef: '5252344078-20261203-0A1B2C3D4E5F-6A' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/record-what-an-integration-knows-about-an-invoice | API reference}
     */
    update: (id: string, params: InvoiceUpdateParams, options?: RequestOptions): Promise<Invoice> =>
      this.request<Invoice>('PATCH', `/invoices/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.invoices.delete('invc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/delete-an-invoice | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/invoices/${id}`, options),

    /**
     * Emails the invoice to its recipient again.
     *
     * @example
     * ```ts
     * const invoice = await client.invoices.resend('invc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/invoices/send-an-invoice-again | API reference}
     */
    resend: (id: string, options?: RequestOptions): Promise<Invoice> =>
      this.request<Invoice>('POST', `/invoices/${id}/resend`, options),
  }

  /**
   * Carts that never became an order, read-only, each `active` or `abandoned`
   * as the reports count it. Filter with `with_status: ['abandoned']` for the
   * carts a merchant follows up. A completed cart is read through its order.
   */
  readonly carts = {
    /**
     * @example
     * ```ts
     * const { data: carts } = await client.carts.list({
     *   with_status: ['abandoned'],
     *   contactable: true,
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-carts | API reference}
     */
    list: (
      params?: ListParams<CartFilters, CartSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<CartSummary>> =>
      this.request<PaginatedResponse<CartSummary>>('GET', '/carts', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const cart = await client.carts.get('cart_UkLWZg9DAJ', { expand: ['customer'] })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/get-a-cart | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Cart> =>
      this.request<Cart>('GET', `/carts/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  readonly returns = {
    /**
     * @example
     * ```ts
     * const { data: returns } = await client.returns.list({
     *   status_eq: 'requested',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-returns | API reference}
     */
    list: (
      params?: ListParams<ReturnFilters, ReturnSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Return>> =>
      this.request<PaginatedResponse<Return>>('GET', '/returns', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Return> =>
      this.request<Return>('GET', `/returns/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  readonly exchanges = {
    /**
     * @example
     * ```ts
     * const { data: exchanges } = await client.exchanges.list({
     *   status_eq: 'received',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-exchanges | API reference}
     */
    list: (
      params?: ListParams<ExchangeFilters, ExchangeSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Exchange>> =>
      this.request<PaginatedResponse<Exchange>>('GET', '/exchanges', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Exchange> =>
      this.request<Exchange>('GET', `/exchanges/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  readonly claims = {
    /**
     * @example
     * ```ts
     * const { data: claims } = await client.claims.list({
     *   status_eq: 'open',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/orders/list-claims | API reference}
     */
    list: (
      params?: ListParams<ClaimFilters, ClaimSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Claim>> =>
      this.request<PaginatedResponse<Claim>>('GET', '/claims', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Claim> =>
      this.request<Claim>('GET', `/claims/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  // ============================================
  // Gift card batches (bulk issuance)
  // ============================================

  /**
   * Bulk-issue gift cards in groups of `codes_count`. The server generates
   * codes inline for batches up to `Spree.config.gift_card_batch_web_limit`
   * (default 500); larger batches enqueue a background job. The
   * SPA-facing list view filters cards by batch through
   * `/gift_cards?q[gift_card_batch_id_eq]=…`.
   */
  readonly giftCardBatches = {
    /**
     * @example
     * ```ts
     * const { data: batches } = await client.giftCardBatches.list({ page: 1, limit: 25 })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/list-gift-card-batches | API reference}
     */
    list: (
      params?: ListParams<GiftCardBatchFilters, GiftCardBatchSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<GiftCardBatch>> =>
      this.request<PaginatedResponse<GiftCardBatch>>('GET', '/gift_card_batches', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const batch = await client.giftCardBatches.get('gcb_K3zr8x')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/get-a-gift-card-batch | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<GiftCardBatch> =>
      this.request<GiftCardBatch>('GET', `/gift_card_batches/${id}`, options),

    /**
     * @example
     * ```ts
     * const batch = await client.giftCardBatches.create({
     *   prefix: 'WELCOME',
     *   amount: '25.00',
     *   currency: 'USD',
     *   codes_count: 100,
     *   expires_at: '2030-12-31',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/gift-cards/create-a-gift-card-batch | API reference}
     */
    create: (params: GiftCardBatchCreateParams, options?: RequestOptions): Promise<GiftCardBatch> =>
      this.request<GiftCardBatch>('POST', '/gift_card_batches', { ...options, body: params }),
  }

  // ============================================
  // Tax configuration
  // ============================================

  /**
   * Tax rates for the built-in engine. A rate names the jurisdiction it
   * applies to — a country and optionally one of its states — rather than a
   * zone; one naming no country taxes everywhere.
   */
  readonly taxRates = {
    /**
     * @example
     * ```ts
     * const { data: taxRates } = await client.taxRates.list({ country_code_eq: 'DE' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/list-tax-rates | API reference}
     */
    list: (
      params?: ListParams<TaxRateFilters, TaxRateSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<TaxRate>> =>
      this.request<PaginatedResponse<TaxRate>>('GET', '/tax_rates', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const taxRate = await client.taxRates.get('tax_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/get-a-tax-rate | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<TaxRate> =>
      this.request<TaxRate>('GET', `/tax_rates/${id}`, { ...options, params: getParams(params) }),

    /**
     * @example
     * ```ts
     * // A rate names the jurisdiction it applies to; one naming no country taxes everywhere.
     * const taxRate = await client.taxRates.create({
     *   name: 'German VAT',
     *   rate_percent: '19',
     *   country_code: 'DE',
     *   tax_category_id: 'txc_UkLWZg9DAJ',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/create-a-tax-rate | API reference}
     */
    create: (params: TaxRateCreateParams, options?: RequestOptions): Promise<TaxRate> =>
      this.request<TaxRate>('POST', '/tax_rates', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const taxRate = await client.taxRates.update('tax_UkLWZg9DAJ', { rate_percent: '7' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/update-a-tax-rate | API reference}
     */
    update: (id: string, params: TaxRateUpdateParams, options?: RequestOptions): Promise<TaxRate> =>
      this.request<TaxRate>('PATCH', `/tax_rates/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.taxRates.delete('tax_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/delete-a-tax-rate | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/tax_rates/${id}`, options),
  }

  /**
   * The tax engines this installation has available, each declaring the
   * domains it cannot handle — so a dashboard can warn that pairing the
   * built-in engine with a US market means no local sales tax, rather than
   * letting a merchant discover it at checkout.
   */
  readonly taxProviders = {
    list: (options?: RequestOptions): Promise<PaginatedResponse<TaxProviderOption>> =>
      this.request<PaginatedResponse<TaxProviderOption>>('GET', '/tax_providers', options),
    /**
     * Searches one engine's own tax codes, for the tax category form. Empty for
     * an engine without a search (`tax_code_lookup: false`) or a query shorter
     * than two characters.
     *
     * @example
     * ```ts
     * const { data: codes } = await client.taxProviders.taxCodes('avalara', { q: 'clothing' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/search-a-tax-providers-tax-codes | API reference}
     */
    taxCodes: (
      id: string,
      params: { q: string },
      options?: RequestOptions,
    ): Promise<{ data: TaxCodeOption[] }> =>
      this.request<{ data: TaxCodeOption[] }>('GET', `/tax_providers/${id}/tax_codes`, {
        ...options,
        params: { q: params.q },
      }),
  }

  /**
   * How this installation can pay its sellers. Discovery only — which one a
   * store uses is a store preference, so there is nothing here to create.
   *
   * Each says whether it is usable by this store today, and whether it needs
   * sellers to hold an account with it: choosing one changes what the
   * marketplace has to ask of its sellers before it can pay them.
   */
  readonly payoutProviders = {
    list: (options?: RequestOptions): Promise<PaginatedResponse<StorePayoutProvider>> =>
      this.request<PaginatedResponse<StorePayoutProvider>>('GET', '/payout_providers', options),
  }

  // ============================================
  // Companies (business customers)
  // ============================================

  /**
   * Business customers as an organization tree: self-referential company
   * nodes (`kind: 'company' | 'division'`), each with an address book and
   * members whose standing covers the node's subtree. A legal-entity node
   * holds the tax registration that goes on its invoices and the exemption
   * certificates that decide whether its purchases are taxed; a division
   * reads both through its nearest legal-entity ancestor.
   *
   * List roots with `{ parent_id_null: 1 }` and a node's children with
   * `{ parent_id_eq: 'comp_…' }`. Deleting a node destroys its subtree.
   *
   * Address-book entries, memberships and invitations all belong to a node,
   * so every one of them is reached through it.
   */
  readonly companies = {
    /**
     * @example
     * ```ts
     * const { data: companies } = await client.companies.list({ search: 'Acme' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/list-companies | API reference}
     */
    list: (
      params?: ListParams<CompanyFilters, CompanySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Company>> =>
      this.request<PaginatedResponse<Company>>('GET', '/companies', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Company> =>
      this.request<Company>('GET', `/companies/${id}`, { ...options, params: getParams(params) }),

    /**
     * @example
     * ```ts
     * const company = await client.companies.create({
     *   name: 'Globex Corporation',
     *   external_references: { erp: 'GLBX-42' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/create-a-company | API reference}
     */
    create: (params: CompanyCreateParams, options?: RequestOptions): Promise<Company> =>
      this.request<Company>('POST', '/companies', { ...options, body: params }),

    /**
     * Re-parenting is an ordinary update — depth, cycle and store revalidate.
     *
     * @example
     * ```ts
     * const company = await client.companies.update('comp_UkLWZg9DAJ', {
     *   name: 'Acme Industrial Group',
     *   po_number_required: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/update-a-company | API reference}
     */
    update: (id: string, params: CompanyUpdateParams, options?: RequestOptions): Promise<Company> =>
      this.request<Company>('PATCH', `/companies/${id}`, { ...options, body: params }),

    /** Destroys the node and its whole subtree. */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/companies/${id}`, options),

    addresses: {
      /**
       * @example
       * ```ts
       * const { data: addresses } = await client.companies.addresses.list('comp_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/list-company-addresses | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<AddressFilters, AddressSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Address>> =>
        this.request<PaginatedResponse<Address>>('GET', `/companies/${companyId}/addresses`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * const address = await client.companies.addresses.create('comp_UkLWZg9DAJ', {
       *   first_name: 'Jane',
       *   last_name: 'Doe',
       *   company: 'Acme Wholesale',
       *   label: 'Warehouse',
       *   address1: '350 Fifth Avenue',
       *   city: 'New York',
       *   postal_code: '10118',
       *   country_code: 'US',
       *   state_code: 'NY',
       *   phone: '+12125551234',
       *   default_shipping: true,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/create-a-company-address | API reference}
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

      get: (companyId: string, id: string, options?: RequestOptions): Promise<Address> =>
        this.request<Address>('GET', `/companies/${companyId}/addresses/${id}`, options),

      /**
       * Address fields edit the entry in place, so send only what changes.
       *
       * @example
       * ```ts
       * const address = await client.companies.addresses.update('comp_UkLWZg9DAJ', 'addr_k5nR8xLqPz', {
       *   label: 'Northern Warehouse',
       *   default_billing: true,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/update-a-company-address | API reference}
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

      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/addresses/${id}`, options),
    },

    /**
     * The people with standing over the node (and, through it, its subtree).
     * `create` takes an email and does the right thing: a membership for an
     * existing customer, a CompanyInvitation otherwise — check the returned
     * id prefix (`cmem_` vs `cinv_`).
     */
    memberships: {
      /**
       * @example
       * ```ts
       * const { data: members } = await client.companies.memberships.list('comp_86Rf07xd4z')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/list-company-members | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<CompanyMembershipFilters, CompanyMembershipSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CompanyMembership>> =>
        this.request<PaginatedResponse<CompanyMembership>>(
          'GET',
          `/companies/${companyId}/memberships`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      /**
       * @example
       * ```ts
       * // An existing customer becomes a member immediately; an unknown email
       * // becomes an invitation (check the returned id prefix: cmem_ vs cinv_).
       * const member = await client.companies.memberships.create('comp_86Rf07xd4z', {
       *   customer_email: 'buyer@example.com',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/add-a-member | API reference}
       */
      create: (
        companyId: string,
        params: CompanyMembershipCreateParams,
        options?: RequestOptions,
      ): Promise<CompanyMembership | CompanyInvitation> =>
        this.request<CompanyMembership | CompanyInvitation>(
          'POST',
          `/companies/${companyId}/memberships`,
          { ...options, body: params },
        ),

      get: (companyId: string, id: string, options?: RequestOptions): Promise<CompanyMembership> =>
        this.request<CompanyMembership>(
          'GET',
          `/companies/${companyId}/memberships/${id}`,
          options,
        ),

      /**
       * Gives a member another of the company's roles.
       *
       * @example
       * ```ts
       * const member = await client.companies.memberships.update('comp_86Rf07xd4z', 'cmem_UkLWZg9DAJ', {
       *   role_id: 'crole_k5nR8xLq',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/change-a-member-role | API reference}
       */
      update: (
        companyId: string,
        id: string,
        params: UpdateCompanyMembershipParams,
        options?: RequestOptions,
      ): Promise<CompanyMembership> =>
        this.request<CompanyMembership>('PATCH', `/companies/${companyId}/memberships/${id}`, {
          ...options,
          body: params,
        }),

      /** Withdraws the member's standing. The customer account is untouched. */
      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/memberships/${id}`, options),
    },

    /** The node's member roles, read only: every company has `admin` and `buyer`. */
    roles: {
      /**
       * @example
       * ```ts
       * // Every company has the built-in `admin` and `buyer` roles.
       * const { data: roles } = await client.companies.roles.list('comp_86Rf07xd4z')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/list-company-roles | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<CompanyRoleFilters, CompanyRoleSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CompanyRole>> =>
        this.request<PaginatedResponse<CompanyRole>>('GET', `/companies/${companyId}/roles`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),
    },

    invitations: {
      /**
       * @example
       * ```ts
       * const { data: invitations } = await client.companies.invitations.list('comp_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/list-company-invitations | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<CompanyInvitationFilters, CompanyInvitationSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CompanyInvitation>> =>
        this.request<PaginatedResponse<CompanyInvitation>>(
          'GET',
          `/companies/${companyId}/invitations`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (companyId: string, id: string, options?: RequestOptions): Promise<CompanyInvitation> =>
        this.request<CompanyInvitation>(
          'GET',
          `/companies/${companyId}/invitations/${id}`,
          options,
        ),

      /** Revokes a pending invitation; its token then stops resolving. */
      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/invitations/${id}`, options),
    },

    /**
     * The business's own tax registrations, one per kind. A company
     * registration takes precedence over the buyer's own when a sale is for
     * that business, because the invoice is addressed to the entity rather
     * than the person who placed the order.
     */
    taxIdentifiers: {
      /**
       * @example
       * ```ts
       * const { data: registrations } = await client.companies.taxIdentifiers.list('comp_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/list-company-tax-registrations | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<TaxIdentifierFilters, TaxIdentifierSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<TaxIdentifier>> =>
        this.request<PaginatedResponse<TaxIdentifier>>(
          'GET',
          `/companies/${companyId}/tax_identifiers`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),

      get: (companyId: string, id: string, options?: RequestOptions): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>(
          'GET',
          `/companies/${companyId}/tax_identifiers/${id}`,
          options,
        ),

      /**
       * @example
       * ```ts
       * // A business registration outranks the buyer's own when the sale is for that business.
       * const registration = await client.companies.taxIdentifiers.create('comp_UkLWZg9DAJ', {
       *   kind: 'eu_vat',
       *   value: 'DE123456789',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/create-a-company-tax-registration | API reference}
       */
      create: (
        companyId: string,
        params: TaxIdentifierCreateParams,
        options?: RequestOptions,
      ): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>('POST', `/companies/${companyId}/tax_identifiers`, {
          ...options,
          body: params,
        }),

      update: (
        companyId: string,
        id: string,
        params: TaxIdentifierUpdateParams,
        options?: RequestOptions,
      ): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>('PATCH', `/companies/${companyId}/tax_identifiers/${id}`, {
          ...options,
          body: params,
        }),

      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/companies/${companyId}/tax_identifiers/${id}`, options),

      /**
       * Asks the registry again. A registry answers only "valid now", so a
       * number verified last year may have been deregistered since. Returns
       * `202` with the check queued.
       *
       * @example
       * ```ts
       * // A registry answers only "valid now", so a number verified last year may
       * // have been deregistered since. The check is queued; poll for the verdict.
       * const registration = await client.companies.taxIdentifiers.validate(
       *   'comp_UkLWZg9DAJ',
       *   'txi_UkLWZg9DAJ',
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/re-check-a-company-tax-registration | API reference}
       */
      validate: (companyId: string, id: string, options?: RequestOptions): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>(
          'POST',
          `/companies/${companyId}/tax_identifiers/${id}/validate`,
          options,
        ),
    },

    /**
     * Exemption evidence. Certificates start `pending` and exempt nothing
     * until verified; `active` — not `status` — answers whether one exempts a
     * sale, since a verified certificate stops counting once its expiry date
     * passes.
     *
     * Upload the document via `files.upload()` first and pass the
     * returned `signed_id` as `document_signed_id`. To read it back, fetch
     * `document_url` with the `Authorization` header and drive the browser
     * download from a Blob — the bytes are streamed through the API rather
     * than served from storage, so a top-level navigation carrying no JWT
     * will not work.
     */
    taxExemptionCertificates: {
      /**
       * @example
       * ```ts
       * const { data: certificates } =
       *   await client.companies.taxExemptionCertificates.list('comp_UkLWZg9DAJ')
       *
       * // `active` — not `status` — answers whether one exempts a sale: a verified
       * // certificate stops counting once its expiry date passes.
       * const applying = certificates.filter((certificate) => certificate.active)
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/list-tax-exemption-certificates | API reference}
       */
      list: (
        companyId: string,
        params?: ListParams<TaxExemptionCertificateFilters, TaxExemptionCertificateSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<TaxExemptionCertificate>> =>
        this.request<PaginatedResponse<TaxExemptionCertificate>>(
          'GET',
          `/companies/${companyId}/tax_exemption_certificates`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      /**
       * @example
       * ```ts
       * // The document is served through the API, so fetch it with the API key,
       * // then drive the browser download from a Blob.
       * const certificate = await client.companies.taxExemptionCertificates.get(
       *   'comp_UkLWZg9DAJ',
       *   'cert_k5nR8xLqPz',
       * )
       *
       * if (certificate.document_url) {
       *   const response = await fetch(`https://your-store.com${certificate.document_url}`, {
       *     headers: { 'X-Spree-API-Key': 'sk_xxx' },
       *   })
       *   if (!response.ok) throw new Error(`Download failed: ${response.status}`)
       *
       *   const url = URL.createObjectURL(await response.blob())
       *   const link = Object.assign(document.createElement('a'), {
       *     href: url,
       *     download: certificate.document_filename ?? 'certificate',
       *   })
       *   link.click()
       *   URL.revokeObjectURL(url)
       * }
       * ```
       */
      get: (
        companyId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<TaxExemptionCertificate> =>
        this.request<TaxExemptionCertificate>(
          'GET',
          `/companies/${companyId}/tax_exemption_certificates/${id}`,
          { ...options, params: getParams(params) },
        ),

      /**
       * @example
       * ```ts
       * // `signed_id` comes from `client.files.upload(file, { visibility: 'private' })`.
       * const certificate = await client.companies.taxExemptionCertificates.create('comp_UkLWZg9DAJ', {
       *   certificate_number: 'DE-RESALE-7',
       *   tax_exemption_reason_id: 'txr_UkLWZg9DAJ',
       *   country_code: 'DE',
       *   document_signed_id: signed_id,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/create-a-tax-exemption-certificate | API reference}
       */
      create: (
        companyId: string,
        params: TaxExemptionCertificateCreateParams,
        options?: RequestOptions,
      ): Promise<TaxExemptionCertificate> =>
        this.request<TaxExemptionCertificate>(
          'POST',
          `/companies/${companyId}/tax_exemption_certificates`,
          { ...options, body: params },
        ),

      /**
       * @example
       * ```ts
       * const certificate = await client.companies.taxExemptionCertificates.update(
       *   'comp_UkLWZg9DAJ',
       *   'cert_k5nR8xLqPz',
       *   { issuing_authority: 'Finanzamt Berlin', expires_at: '2027-12-31T23:59:59Z' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/update-a-tax-exemption-certificate | API reference}
       */
      update: (
        companyId: string,
        id: string,
        params: TaxExemptionCertificateUpdateParams,
        options?: RequestOptions,
      ): Promise<TaxExemptionCertificate> =>
        this.request<TaxExemptionCertificate>(
          'PATCH',
          `/companies/${companyId}/tax_exemption_certificates/${id}`,
          { ...options, body: params },
        ),

      /**
       * Accepts the certificate, which is what makes it exempt sales. Only a
       * pending certificate can be accepted. An installation that checks
       * numbers against a registry, or requires a second approval, can refuse
       * here — the refusal arrives as a validation error.
       *
       * @example
       * ```ts
       * // Accepting is what makes a certificate exempt sales. Only a pending one can
       * // be accepted, and an installation's own checks can refuse here.
       * const certificate = await client.companies.taxExemptionCertificates.verify(
       *   'comp_UkLWZg9DAJ',
       *   'cert_UkLWZg9DAJ',
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/verify-a-tax-exemption-certificate | API reference}
       */
      verify: (
        companyId: string,
        id: string,
        options?: RequestOptions,
      ): Promise<TaxExemptionCertificate> =>
        this.request<TaxExemptionCertificate>(
          'PATCH',
          `/companies/${companyId}/tax_exemption_certificates/${id}/verify`,
          options,
        ),

      /**
       * Withdraws accepted evidence. A verified certificate cannot be deleted
       * — how a sale was taxed has to stay explainable — so this is the way
       * out.
       *
       * @example
       * ```ts
       * // A verified certificate cannot be deleted — how a sale was taxed has to stay
       * // explainable — so revoking is the way out.
       * const certificate = await client.companies.taxExemptionCertificates.revoke(
       *   'comp_UkLWZg9DAJ',
       *   'cert_UkLWZg9DAJ',
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/companies/revoke-a-tax-exemption-certificate | API reference}
       */
      revoke: (
        companyId: string,
        id: string,
        options?: RequestOptions,
      ): Promise<TaxExemptionCertificate> =>
        this.request<TaxExemptionCertificate>(
          'PATCH',
          `/companies/${companyId}/tax_exemption_certificates/${id}/revoke`,
          options,
        ),

      /** Only a certificate still awaiting a decision can be deleted. */
      delete: (companyId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>(
          'DELETE',
          `/companies/${companyId}/tax_exemption_certificates/${id}`,
          options,
        ),
    },
  }

  // ============================================
  // Catalogs (assortment + optional price list)
  // ============================================

  /**
   * Catalogs narrow what an audience sees and, through an attached price
   * list, what they pay. Audiences are assignments: a channel, a customer
   * group, a market, or a company node (covering its subtree).
   */
  readonly catalogs = {
    /**
     * @example
     * ```ts
     * const { data: catalogs } = await client.catalogs.list({ active_eq: true })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/list-catalogs | API reference}
     */
    list: (
      params?: ListParams<CatalogFilters, CatalogSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Catalog>> =>
      this.request<PaginatedResponse<Catalog>>('GET', '/catalogs', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Catalog> =>
      this.request<Catalog>('GET', `/catalogs/${id}`, { ...options, params: getParams(params) }),

    /**
     * @example
     * ```ts
     * // The catalog and the price list it charges through are written together, so
     * // standing up an agreement never means visiting the price-lists page.
     * const catalog = await client.catalogs.create({
     *   name: 'VIP Assortment',
     *   price_list: { price_adjustment_percentage: '-15.0' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/create-a-catalog | API reference}
     */
    create: (params: CatalogCreateParams, options?: RequestOptions): Promise<Catalog> =>
      this.request<Catalog>('POST', '/catalogs', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const catalog = await client.catalogs.update('cat_UkLWZg9DAJ', {
     *   name: 'Wholesale Plus',
     *   minimum_order_quantity: 10,
     *   order_multiple: 5,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/update-a-catalog | API reference}
     */
    update: (id: string, params: CatalogUpdateParams, options?: RequestOptions): Promise<Catalog> =>
      this.request<Catalog>('PATCH', `/catalogs/${id}`, { ...options, body: params }),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/catalogs/${id}`, options),

    /**
     * The catalog's assortment. Rows carry `catalog_price` when asked for
     * with `expand: ['catalog_price']` — what a buyer on this agreement pays
     * and where the amount comes from.
     */
    products: this.productMembership<CatalogProduct>('/catalogs'),

    /**
     * Puts the agreement into effect: its audience starts seeing its
     * assortment and paying its prices. Refused for a catalog nobody is
     * assigned to, which would reach no buyer.
     *
     * @example
     * ```ts
     * // Puts the agreement into effect. Refused for a catalog nobody is assigned
     * // to, which would reach no buyer.
     * const catalog = await client.catalogs.activate('cat_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/activate-a-catalog | API reference}
     */
    activate: (id: string, options?: RequestOptions): Promise<Catalog> =>
      this.request<Catalog>('PATCH', `/catalogs/${id}/activate`, options),

    /**
     * Takes it out of effect; everything it holds survives untouched.
     *
     * @example
     * ```ts
     * // Takes it out of effect; its assignments, terms and prices survive.
     * const catalog = await client.catalogs.deactivate('cat_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/deactivate-a-catalog | API reference}
     */
    deactivate: (id: string, options?: RequestOptions): Promise<Catalog> =>
      this.request<Catalog>('PATCH', `/catalogs/${id}/deactivate`, options),

    /**
     * Copies the attached price list's products into the assortment.
     * Explicit by design — an empty assortment is a pricing-only overlay
     * (nothing hidden), so making a catalog restrictive is deliberate.
     *
     * @example
     * ```ts
     * const { added_count } = await client.catalogs.importProducts('cat_86Rf07xd4z')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/import-price-list-products-into-a-catalog | API reference}
     */
    importProducts: (id: string, options?: RequestOptions): Promise<ProductMembershipResult> =>
      this.request<ProductMembershipResult>('POST', `/catalogs/${id}/import_products`, options),

    /**
     * Shows the catalog to an audience.
     *
     * @example
     * ```ts
     * // A company assignment covers the node and its whole subtree.
     * const assignment = await client.catalogs.assign('cat_86Rf07xd4z', {
     *   assignable_type: 'company',
     *   assignable_id: 'comp_86Rf07xd4z',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/assign-a-catalog-to-an-audience | API reference}
     */
    assign: (
      id: string,
      params: CatalogAssignParams,
      options?: RequestOptions,
    ): Promise<CatalogAssignment> =>
      this.request<CatalogAssignment>('POST', `/catalogs/${id}/assign`, {
        ...options,
        body: params,
      }),

    /**
     * A catalog's quantity terms. The catalog-wide default is a pair of
     * fields on the catalog itself, so this is strictly the overrides.
     *
     * Written as a whole set at the grain a merchant states them at (per
     * product, over rows the database keeps per variant). Read them back on
     * the assortment rows instead: `catalogs.products.list(id, { expand:
     * ['quantity_rule'] })`.
     */
    quantityRules: {
      /**
       * Writes the whole set in one request. A product whose pair is both
       * null has its terms cleared; a product not yet in the assortment is
       * added, since a term with nothing to apply to is not a reachable
       * state.
       *
       * @example
       * ```ts
       * // Keyed by product. Both values null clears that product's terms.
       * await client.catalogs.quantityRules.upsert('cat_UkLWZg9DAJ', {
       *   terms: {
       *     prod_86Rf07xd4z: { minimum_order_quantity: 48, order_multiple: 24 },
       *     prod_9XbR2kQwLm: { minimum_order_quantity: null, order_multiple: null },
       *   },
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/set-catalog-quantity-rules | API reference}
       */
      upsert: (
        catalogId: string,
        params: CatalogProductTermsParams,
        options?: RequestOptions,
      ): Promise<void> =>
        this.request<void>('PUT', `/catalogs/${catalogId}/quantity_rules`, {
          ...options,
          body: params,
        }),
    },

    /** The order minimum in each currency this agreement states one for. */
    orderMinimums: {
      /**
       * @example
       * ```ts
       * const { data: orderMinimums } = await client.catalogs.orderMinimums.list('cat_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/list-catalog-order-minimums | API reference}
       */
      list: (
        catalogId: string,
        params?: ListParams<CatalogOrderMinimumFilters, CatalogOrderMinimumSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CatalogOrderMinimum>> =>
        this.request<PaginatedResponse<CatalogOrderMinimum>>(
          'GET',
          `/catalogs/${catalogId}/order_minimums`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      /**
       * @example
       * ```ts
       * const orderMinimum = await client.catalogs.orderMinimums.create('cat_UkLWZg9DAJ', {
       *   currency: 'USD',
       *   amount: '500.00',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/create-a-catalog-order-minimum | API reference}
       */
      create: (
        catalogId: string,
        params: CatalogOrderMinimumParams,
        options?: RequestOptions,
      ): Promise<CatalogOrderMinimum> =>
        this.request<CatalogOrderMinimum>('POST', `/catalogs/${catalogId}/order_minimums`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const orderMinimum = await client.catalogs.orderMinimums.update(
       *   'cat_UkLWZg9DAJ',
       *   'com_k5nR8xLqPz',
       *   { amount: '750.00' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/update-a-catalog-order-minimum | API reference}
       */
      update: (
        catalogId: string,
        id: string,
        params: CatalogOrderMinimumParams,
        options?: RequestOptions,
      ): Promise<CatalogOrderMinimum> =>
        this.request<CatalogOrderMinimum>('PATCH', `/catalogs/${catalogId}/order_minimums/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.catalogs.orderMinimums.delete('cat_UkLWZg9DAJ', 'com_k5nR8xLqPz')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/catalogs/delete-a-catalog-order-minimum | API reference}
       */
      delete: (catalogId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/catalogs/${catalogId}/order_minimums/${id}`, options),
    },
  }

  readonly catalogAssignments = {
    /** Withdraws the catalog from an audience. */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/catalog_assignments/${id}`, options),
  }

  // ============================================
  // Exports (CSV: products, orders, customers, …)
  // ============================================

  /**
   * Queues asynchronous CSV exports and reports their progress. After
   * `create()`, poll `get(id)` until `done === true`, then fetch
   * `download_url` (with `Authorization: Bearer …`) and drive the browser
   * download via a Blob — top-level navigation cannot carry an in-memory
   * JWT, so `window.location.href = download_url` does not work.
   */
  readonly exports = {
    /**
     * @example
     * ```ts
     * const { data: exports } = await client.exports.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/exports/list-exports | API reference}
     */
    list: (
      params?: ListParams<ExportFilters, ExportSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Export>> =>
      this.request<PaginatedResponse<Export>>('GET', '/exports', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const exp = await client.exports.get('exp_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/exports/show-an-export | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Export> =>
      this.request<Export>('GET', `/exports/${id}`, options),

    /**
     * @example
     * ```ts
     * const exp = await client.exports.create({
     *   type: 'products',
     *   search_params: { name_cont: 'shirt' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/exports/create-an-export | API reference}
     */
    create: (params: ExportCreateParams, options?: RequestOptions): Promise<Export> =>
      this.request<Export>('POST', '/exports', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.exports.delete('exp_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/exports/delete-an-export | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/exports/${id}`, options),
  }

  // ============================================
  // Maintenance tasks
  // ============================================

  /**
   * The upgrade manifest as an ordered checklist: what this release still
   * needs run, the operator notes each step carries, and how each last went.
   *
   * Read-only — running a step is starting the task it names through
   * `maintenanceTaskRuns.create()` with the step's own `task_name` and
   * `arguments`.
   */
  readonly upgradeSteps = {
    list: (options?: RequestOptions): Promise<{ data: UpgradeStep[]; meta: UpgradeStepsMeta }> =>
      this.request<{ data: UpgradeStep[]; meta: UpgradeStepsMeta }>(
        'GET',
        '/upgrade_steps',
        options,
      ),
  }

  /**
   * Runs of a maintenance task — the progress to poll while one is working and
   * the audit trail afterwards (who ran what, with which arguments, and how it
   * ended).
   *
   * After `create()`, poll `get(id)` while `active` is true; show `tick_count`
   * against `tick_total`, or `tick_count` alone when the task could not count
   * its collection. `cancel` stops an active run for good. There is no delete:
   * a run records work that touched merchant data.
   */
  readonly maintenanceTaskRuns = {
    /**
     * @example
     * ```ts
     * const { data: runs } = await client.maintenanceTaskRuns.list({ status_eq: 'succeeded' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/maintenance-tasks/list-maintenance-task-runs | API reference}
     */
    list: (
      params?: ListParams & Record<string, unknown>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<MaintenanceTaskRun>> =>
      this.request<PaginatedResponse<MaintenanceTaskRun>>('GET', '/maintenance_task_runs', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const run = await client.maintenanceTaskRuns.get('mtr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/maintenance-tasks/retrieve-a-maintenance-task-run | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<MaintenanceTaskRun> =>
      this.request<MaintenanceTaskRun>('GET', `/maintenance_task_runs/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const run = await client.maintenanceTaskRuns.create({
     *   task_name: 'capture_methods',
     *   dry_run: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/maintenance-tasks/start-a-maintenance-task | API reference}
     */
    create: (
      params: MaintenanceTaskRunCreateParams,
      options?: RequestOptions,
    ): Promise<MaintenanceTaskRun> =>
      this.request<MaintenanceTaskRun>('POST', '/maintenance_task_runs', {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * const run = await client.maintenanceTaskRuns.cancel('mtr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/maintenance-tasks/cancel-a-maintenance-task-run | API reference}
     */
    cancel: (id: string, options?: RequestOptions): Promise<MaintenanceTaskRun> =>
      this.request<MaintenanceTaskRun>(
        'POST',
        `/maintenance_task_runs/${id}/cancellation`,
        options,
      ),
  }

  // ============================================
  // Imports (CSV: products, customers, …)
  // ============================================

  /**
   * Queues asynchronous CSV imports and drives the mapping flow. Upload the
   * file via `files.upload()` first, then `create()` the import with
   * the returned `signed_id` as `attachment_signed_id` — the response is in the `mapping` state and
   * carries `schema_fields`, `csv_headers`, a `sample_row` and the
   * auto-assigned `mappings`. Adjust mappings if needed and call
   * `completeMapping(id)` to start processing, then poll `get(id)` while
   * `status` is `completed_mapping`/`processing` (`completed`/`failed` are
   * terminal). Failed rows are listed via `rows.list(id, { status_eq:
   * 'failed' })` (flat Ransack predicates, wrapped into `q[...]` by
   * `transformListParams`) and can be re-processed with `retryFailedRows(id)`.
   */
  readonly imports = {
    /**
     * @example
     * ```ts
     * const { data: imports } = await client.imports.list({
     *   status_eq: 'failed',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/imports/list-imports | API reference}
     */
    list: (
      params?: ListParams<ImportFilters, ImportSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Import>> =>
      this.request<PaginatedResponse<Import>>('GET', '/imports', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const productImport = await client.imports.get('imp_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/imports/show-an-import | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Import> =>
      this.request<Import>('GET', `/imports/${id}`, options),

    /**
     * @example
     * ```ts
     * // Upload the CSV with `client.files.upload(file, { visibility: 'private' })`
     * // first and pass its `signed_id`. The import then waits in `mapping`, with the
     * // columns assigned automatically.
     * const productImport = await client.imports.create({
     *   type: 'products',
     *   attachment_signed_id: 'eyJfcmFpbHMiOnsiZGF0YSI6MSwicHVyIjoiYmxvYl9pZCJ9fQ==--a1b2c3',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/imports/create-an-import | API reference}
     */
    create: (params: ImportCreateParams, options?: RequestOptions): Promise<Import> =>
      this.request<Import>('POST', '/imports', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // Omit `mappings` to accept the columns assigned on create.
     * const productImport = await client.imports.completeMapping('imp_UkLWZg9DAJ', {
     *   mappings: [
     *     { schema_field: 'slug', file_column: 'handle' },
     *     { schema_field: 'price', file_column: 'price_usd' },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/imports/complete-mapping-and-start-processing | API reference}
     */
    completeMapping: (
      id: string,
      params?: ImportCompleteMappingParams,
      options?: RequestOptions,
    ): Promise<Import> =>
      this.request<Import>('PATCH', `/imports/${id}/complete_mapping`, {
        ...options,
        body: params ?? {},
      }),

    /**
     * @example
     * ```ts
     * const productImport = await client.imports.retryFailedRows('imp_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/imports/retry-failed-rows | API reference}
     */
    retryFailedRows: (id: string, options?: RequestOptions): Promise<Import> =>
      this.request<Import>('PATCH', `/imports/${id}/retry_failed_rows`, options),

    /**
     * @example
     * ```ts
     * await client.imports.delete('imp_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/imports/delete-an-import | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/imports/${id}`, options),

    rows: {
      /**
       * @example
       * ```ts
       * const { data: failedRows } = await client.imports.rows.list('imp_UkLWZg9DAJ', {
       *   status_eq: 'failed',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/imports/list-import-rows | API reference}
       */
      list: (
        importId: string,
        params?: ListParams<ImportRowFilters, ImportRowSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<ImportRow>> =>
        this.request<PaginatedResponse<ImportRow>>('GET', `/imports/${importId}/rows`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),
    },
  }

  // ============================================
  // Customers
  // ============================================

  readonly customers = {
    /**
     * @example
     * ```ts
     * const { data: customers } = await client.customers.list({
     *   search: 'jane',
     *   sort: '-created_at',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-customers | API reference}
     */
    list: (
      params?: ListParams<CustomerFilters, CustomerSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Customer>> =>
      this.request<PaginatedResponse<Customer>>('GET', '/customers', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const customer = await client.customers.get('cus_UkLWZg9DAJ', {
     *   expand: ['addresses', 'store_credits'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/show-a-customer | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Customer> =>
      this.request<Customer>('GET', `/customers/${id}`, {
        ...options,
        params: getParams(params),
      }),

    creditCards: {
      /**
       * @example
       * ```ts
       * const { data: cards } = await client.customers.creditCards.list('cus_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-customer-credit-cards | API reference}
       */
      list: (
        customerId: string,
        params?: ListParams<CreditCardFilters, CreditCardSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CreditCard>> =>
        this.request<PaginatedResponse<CreditCard>>(
          'GET',
          `/customers/${customerId}/credit_cards`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),

      /**
       * @example
       * ```ts
       * const card = await client.customers.creditCards.get('cus_UkLWZg9DAJ', 'cc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/show-a-customer-credit-card | API reference}
       */
      get: (
        customerId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<CreditCard> =>
        this.request<CreditCard>('GET', `/customers/${customerId}/credit_cards/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * await client.customers.creditCards.delete('cus_UkLWZg9DAJ', 'cc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/delete-a-customer-credit-card | API reference}
       */
      delete: (customerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/${customerId}/credit_cards/${id}`, options),
    },

    paymentSources: {
      /**
       * @example
       * ```ts
       * const { data: sources } = await client.customers.paymentSources.list('cus_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-customer-payment-sources | API reference}
       */
      list: (
        customerId: string,
        params?: ListParams<PaymentSourceFilters, PaymentSourceSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<PaymentSource>> =>
        this.request<PaginatedResponse<PaymentSource>>(
          'GET',
          `/customers/${customerId}/payment_sources`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),

      /**
       * @example
       * ```ts
       * const source = await client.customers.paymentSources.get('cus_UkLWZg9DAJ', 'psrc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/show-a-customer-payment-source | API reference}
       */
      get: (
        customerId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<PaymentSource> =>
        this.request<PaymentSource>('GET', `/customers/${customerId}/payment_sources/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * await client.customers.paymentSources.delete('cus_UkLWZg9DAJ', 'psrc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/delete-a-customer-payment-source | API reference}
       */
      delete: (customerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/${customerId}/payment_sources/${id}`, options),
    },

    /**
     * @example
     * ```ts
     * const customer = await client.customers.create({
     *   email: 'jane@example.com',
     *   first_name: 'Jane',
     *   last_name: 'Doe',
     *   phone: '+1 212 555 1234',
     *   tags: ['wholesale'],
     *   accepts_email_marketing: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/create-a-customer | API reference}
     */
    create: (params: CustomerCreateParams, options?: RequestOptions): Promise<Customer> =>
      this.request<Customer>('POST', '/customers', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const customer = await client.customers.update('cus_UkLWZg9DAJ', {
     *   first_name: 'Updated',
     *   tags: ['wholesale', 'vip'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/update-a-customer | API reference}
     */
    update: (
      id: string,
      params: CustomerUpdateParams,
      options?: RequestOptions,
    ): Promise<Customer> =>
      this.request<Customer>('PATCH', `/customers/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.customers.delete('cus_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/delete-a-customer | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/customers/${id}`, options),

    /**
     * Everything the store holds about this customer, for answering a GDPR
     * subject access request that arrived by email.
     *
     * @example
     * ```ts
     * // Everything the store holds about the customer, to answer a GDPR access request:
     * const customerData = await client.customers.export('cus_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/export-a-customers-personal-data | API reference}
     */
    export: (id: string, options?: RequestOptions): Promise<Record<string, unknown>> =>
      this.request<Record<string, unknown>>('GET', `/customers/${id}/export`, options),

    /**
     * Erases the customer's personal data, keeping the financial record.
     * Irreversible.
     *
     * @example
     * ```ts
     * // Irreversible: personal data is erased, orders and payments are kept.
     * const customer = await client.customers.anonymize('cus_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/erase-a-customers-personal-data | API reference}
     */
    anonymize: (id: string, options?: RequestOptions): Promise<Customer> =>
      this.request<Customer>('POST', `/customers/${id}/anonymize`, options),

    /**
     * Bulk-attach a set of customers to a set of groups. Both arrays carry
     * prefixed IDs; the server decodes them. Idempotent.
     *
     * @example
     * ```ts
     * const result = await client.customers.bulkAddToGroups({
     *   ids: ['cus_UkLWZg9DAJ', 'cus_QrLWXg9CAJ'],
     *   customer_group_ids: ['cg_UkLWZg9DAJ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/bulk-add-customers-to-groups | API reference}
     */
    bulkAddToGroups: (
      params: CustomerBulkGroupsParams,
      options?: RequestOptions,
    ): Promise<{ customer_count: number; customer_group_count: number }> =>
      this.request('POST', '/customers/bulk_add_to_groups', { ...options, body: params }),

    /**
     * Bulk-detach a set of customers from a set of groups. No-op for
     * non-members. Same shape as `bulkAddToGroups`.
     *
     * @example
     * ```ts
     * const result = await client.customers.bulkRemoveFromGroups({
     *   ids: ['cus_UkLWZg9DAJ'],
     *   customer_group_ids: ['cg_UkLWZg9DAJ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/bulk-remove-customers-from-groups | API reference}
     */
    bulkRemoveFromGroups: (
      params: CustomerBulkGroupsParams,
      options?: RequestOptions,
    ): Promise<{ customer_count: number; customer_group_count: number }> =>
      this.request('POST', '/customers/bulk_remove_from_groups', { ...options, body: params }),

    /**
     * Add each tag name to every customer. Tags are upserted by name.
     *
     * @example
     * ```ts
     * const result = await client.customers.bulkAddTags({
     *   ids: ['cus_UkLWZg9DAJ', 'cus_QrLWXg9CAJ'],
     *   tags: ['vip', 'newsletter'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/bulk-add-tags-to-customers | API reference}
     */
    bulkAddTags: (
      params: BulkTagsParams,
      options?: RequestOptions,
    ): Promise<{ customer_count: number; tag_count: number }> =>
      this.request('POST', '/customers/bulk_add_tags', { ...options, body: params }),

    /**
     * Remove each tag name from every customer. No-op for non-tagged.
     *
     * @example
     * ```ts
     * const result = await client.customers.bulkRemoveTags({
     *   ids: ['cus_UkLWZg9DAJ'],
     *   tags: ['vip'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/bulk-remove-tags-from-customers | API reference}
     */
    bulkRemoveTags: (
      params: BulkTagsParams,
      options?: RequestOptions,
    ): Promise<{ customer_count: number; tag_count: number }> =>
      this.request('POST', '/customers/bulk_remove_tags', { ...options, body: params }),

    addresses: {
      /**
       * @example
       * ```ts
       * const { data: addresses } = await client.customers.addresses.list('cus_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-customer-addresses | API reference}
       */
      list: (
        customerId: string,
        params?: ListParams<AddressFilters, AddressSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Address>> =>
        this.request<PaginatedResponse<Address>>('GET', `/customers/${customerId}/addresses`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      get: (
        customerId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<Address> =>
        this.request<Address>('GET', `/customers/${customerId}/addresses/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * const address = await client.customers.addresses.create('cus_UkLWZg9DAJ', {
       *   first_name: 'Jane',
       *   last_name: 'Doe',
       *   address1: '350 Fifth Avenue',
       *   city: 'New York',
       *   postal_code: '10118',
       *   country_code: 'US',
       *   state_code: 'NY',
       *   phone: '+1 212 555 1234',
       *   label: 'Office',
       *   is_default_shipping: true,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/create-a-customer-address | API reference}
       */
      create: (
        customerId: string,
        params: CustomerAddressCreateParams,
        options?: RequestOptions,
      ): Promise<Address> =>
        this.request<Address>('POST', `/customers/${customerId}/addresses`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const address = await client.customers.addresses.update('cus_UkLWZg9DAJ', 'addr_UkLWZg9DAJ', {
       *   city: 'Manhattan',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/update-a-customer-address | API reference}
       */
      update: (
        customerId: string,
        id: string,
        params: CustomerAddressUpdateParams,
        options?: RequestOptions,
      ): Promise<Address> =>
        this.request<Address>('PATCH', `/customers/${customerId}/addresses/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.customers.addresses.delete('cus_UkLWZg9DAJ', 'addr_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/delete-a-customer-address | API reference}
       */
      delete: (customerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/${customerId}/addresses/${id}`, options),
    },

    /**
     * The customer's own tax registrations — the durable profile value, as
     * opposed to the override entered during a single checkout. A company's
     * registration outranks these when the buyer purchases for a business.
     */
    taxIdentifiers: {
      /**
       * @example
       * ```ts
       * const { data: registrations } = await client.customers.taxIdentifiers.list('cus_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-customer-tax-registrations | API reference}
       */
      list: (
        customerId: string,
        params?: ListParams<TaxIdentifierFilters, TaxIdentifierSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<TaxIdentifier>> =>
        this.request<PaginatedResponse<TaxIdentifier>>(
          'GET',
          `/customers/${customerId}/tax_identifiers`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (customerId: string, id: string, options?: RequestOptions): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>(
          'GET',
          `/customers/${customerId}/tax_identifiers/${id}`,
          options,
        ),

      create: (
        customerId: string,
        params: TaxIdentifierCreateParams,
        options?: RequestOptions,
      ): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>('POST', `/customers/${customerId}/tax_identifiers`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const registration = await client.customers.taxIdentifiers.update(
       *   'cus_UkLWZg9DAJ',
       *   'txi_UkLWZg9DAJ',
       *   { value: 'DE123456789' },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/update-a-customer-tax-registration | API reference}
       */
      update: (
        customerId: string,
        id: string,
        params: TaxIdentifierUpdateParams,
        options?: RequestOptions,
      ): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>('PATCH', `/customers/${customerId}/tax_identifiers/${id}`, {
          ...options,
          body: params,
        }),

      delete: (customerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/${customerId}/tax_identifiers/${id}`, options),

      /**
       * Re-asks the registry. Manual because a registry answers only "valid
       * now" — a number verified last year may have been deregistered since.
       *
       * @example
       * ```ts
       * const registration = await client.customers.taxIdentifiers.validate(
       *   'cust_UkLWZg9DAJ',
       *   'txi_UkLWZg9DAJ',
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/re-check-a-customer-tax-registration | API reference}
       */
      validate: (
        customerId: string,
        id: string,
        options?: RequestOptions,
      ): Promise<TaxIdentifier> =>
        this.request<TaxIdentifier>(
          'POST',
          `/customers/${customerId}/tax_identifiers/${id}/validate`,
          options,
        ),
    },

    /**
     * The customer's timeline, newest first: when they were created, their
     * orders and store credit, and the comments staff left on them.
     */
    activities: {
      /**
       * @example
       * ```ts
       * const activities = await client.customers.activities.list('cust_UkLWZg9DAJ', {
       *   expand: ['actor'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-customer-activities | API reference}
       */
      list: (
        customerId: string,
        params?: ListParams<ActivityFilters, ActivitySort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Activity>> =>
        this.request<PaginatedResponse<Activity>>('GET', `/customers/${customerId}/activities`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * Adds a staff comment.
       *
       * @example
       * ```ts
       * const comment = await client.customers.activities.create('cust_UkLWZg9DAJ', {
       *   body: 'Prefers calls after 5pm.',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/comment-on-a-customer | API reference}
       */
      create: (
        customerId: string,
        params: ActivityCreateParams,
        options?: RequestOptions,
      ): Promise<Activity> =>
        this.request<Activity>('POST', `/customers/${customerId}/activities`, {
          ...options,
          body: params,
        }),

      /**
       * Rewrites a comment the caller wrote.
       *
       * @example
       * ```ts
       * const comment = await client.customers.activities.update('cust_UkLWZg9DAJ', 'act_UkLWZg9DAJ', {
       *   body: 'Prefers calls after 6pm.',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/edit-a-customer-comment | API reference}
       */
      update: (
        customerId: string,
        id: string,
        params: ActivityUpdateParams,
        options?: RequestOptions,
      ): Promise<Activity> =>
        this.request<Activity>('PATCH', `/customers/${customerId}/activities/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * Deletes a comment the caller wrote.
       *
       * @example
       * ```ts
       * await client.customers.activities.delete('cust_UkLWZg9DAJ', 'act_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/delete-a-customer-comment | API reference}
       */
      delete: (customerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/${customerId}/activities/${id}`, options),
    },

    storeCredits: {
      /**
       * @example
       * ```ts
       * const { data: storeCredits } = await client.customers.storeCredits.list('cus_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-customer-store-credits | API reference}
       */
      list: (
        customerId: string,
        params?: ListParams<StoreCreditFilters, StoreCreditSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<StoreCredit>> =>
        this.request<PaginatedResponse<StoreCredit>>(
          'GET',
          `/customers/${customerId}/store_credits`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),

      get: (
        customerId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<StoreCredit> =>
        this.request<StoreCredit>('GET', `/customers/${customerId}/store_credits/${id}`, {
          ...options,
          params: getParams(params),
        }),

      /**
       * @example
       * ```ts
       * const credit = await client.customers.storeCredits.create('cus_UkLWZg9DAJ', {
       *   amount: '25.00',
       *   currency: 'USD',
       *   memo: 'Goodwill credit',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/issue-a-store-credit-to-a-customer | API reference}
       */
      create: (
        customerId: string,
        params: CustomerStoreCreditCreateParams,
        options?: RequestOptions,
      ): Promise<StoreCredit> =>
        this.request<StoreCredit>('POST', `/customers/${customerId}/store_credits`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const credit = await client.customers.storeCredits.update('cus_UkLWZg9DAJ', 'sc_UkLWZg9DAJ', {
       *   memo: 'Reissued for damaged shipment',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/update-a-store-credit | API reference}
       */
      update: (
        customerId: string,
        id: string,
        params: CustomerStoreCreditUpdateParams,
        options?: RequestOptions,
      ): Promise<StoreCredit> =>
        this.request<StoreCredit>('PATCH', `/customers/${customerId}/store_credits/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.customers.storeCredits.delete('cus_UkLWZg9DAJ', 'sc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/delete-a-store-credit | API reference}
       */
      delete: (customerId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/customers/${customerId}/store_credits/${id}`, options),
    },

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.customer),
  }

  /** The consents customers gave or withdrew — evidence of what each one agreed to and when. */
  readonly consentRecords = {
    /**
     * @example
     * ```ts
     * const { data: consentRecords } = await client.consentRecords.list({
     *   email_eq: 'jane@example.com',
     *   sort: '-recorded_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-consent-records | API reference}
     */
    list: (
      params?: ListParams<ConsentRecordFilters, ConsentRecordSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<ConsentRecord>> =>
      this.request<PaginatedResponse<ConsentRecord>>('GET', '/consent_records', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),
  }

  /** Requests customers made to export (`access`) or erase (`erasure`) their personal data. */
  readonly dataRequests = {
    /**
     * @example
     * ```ts
     * const { data: dataRequests } = await client.dataRequests.list({
     *   kind_eq: 'erasure',
     *   sort: '-requested_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/list-data-requests | API reference}
     */
    list: (
      params?: ListParams<DataRequestFilters, DataRequestSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DataRequest>> =>
      this.request<PaginatedResponse<DataRequest>>('GET', '/data_requests', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * Records a request the customer made to the merchant directly and starts
     * answering it. A request of the same kind already in progress is returned
     * instead of a second one.
     *
     * @example
     * ```ts
     * const dataRequest = await client.dataRequests.create({
     *   customer_id: 'cus_UkLWZg9DAJ',
     *   kind: 'access',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/customers/record-a-data-request | API reference}
     */
    create: (params: DataRequestCreateParams, options?: RequestOptions): Promise<DataRequest> =>
      this.request<DataRequest>('POST', '/data_requests', { ...options, body: params }),
  }

  // ============================================
  // Categories
  // ============================================

  /**
   * The media library — every file in the store, whether or not it has been
   * placed on a product. Files are put ON a product through
   * `products.media.create` with a `source_media_id`; this is where they are
   * uploaded, browsed and deleted.
   */
  readonly media = {
    /**
     * @example
     * ```ts
     * // Library images that are not used anywhere yet.
     * const { data: media } = await client.media.list({
     *   unattached: true,
     *   media_type_eq: 'image',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/list-media | API reference}
     */
    list: (
      params?: ListParams<MediaFilters, MediaSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Media>> =>
      this.request<PaginatedResponse<Media>>('GET', '/media', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, options?: RequestOptions): Promise<Media> =>
      this.request<Media>('GET', `/media/${id}`, options),

    /**
     * Upload a file before deciding where it goes.
     *
     * @example
     * ```ts
     * // Upload the file first with `client.files.upload(file)`, then add it here.
     * const media = await client.media.create({
     *   signed_id: 'eyJfcmFpbHMiOnsiZGF0YSI6NDJ9fQ==--8f3a2c',
     *   alt: 'Folded on a table',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/upload-a-file-to-the-library | API reference}
     */
    create: (params: MediaLibraryCreateParams, options?: RequestOptions): Promise<Media> =>
      this.request<Media>('POST', '/media', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const media = await client.media.update('media_UkLWZg9DAJ', {
     *   alt: 'Folded on a table',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/update-a-library-file | API reference}
     */
    update: (
      id: string,
      params: MediaLibraryUpdateParams,
      options?: RequestOptions,
    ): Promise<Media> => this.request<Media>('PATCH', `/media/${id}`, { ...options, body: params }),

    /**
     * Deletes the file. A file still in use is refused (422 with its usage)
     * unless `detach` is set, which removes it from every place using it —
     * product galleries, category and collection images — in one pass.
     * Descriptions embedding it keep a URL that no longer resolves.
     */
    delete: (id: string, params?: { detach?: boolean }, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/media/${id}`, {
        ...options,
        params: params?.detach ? { detach: 'true' } : undefined,
      }),

    /**
     * Where this file is in use. Worth showing before a delete: reuse shares
     * the file, so removing one placement can leave others pointing at it.
     *
     * @example
     * ```ts
     * // Check where a file is used before deleting it.
     * const { data: usage } = await client.media.usage('media_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/media/where-a-file-is-used | API reference}
     */
    usage: (id: string, options?: RequestOptions): Promise<{ data: MediaUsageReference[] }> =>
      this.request<{ data: MediaUsageReference[] }>('GET', `/media/${id}/usage`, options),
  }

  readonly categories = {
    /**
     * @example
     * ```ts
     * const { data: categories } = await client.categories.list({
     *   name_cont: 'Shirts',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/categories/list-categories | API reference}
     */
    list: (
      params?: ListParams<CategoryFilters, CategorySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Category>> =>
      this.request<PaginatedResponse<Category>>('GET', '/categories', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const category = await client.categories.get('ctg_UkLWZg9DAJ', {
     *   expand: ['children', 'ancestors'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/categories/get-a-category | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Category> =>
      this.request<Category>('GET', `/categories/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const category = await client.categories.create({
     *   name: 'Shirts',
     *   parent_id: 'ctg_UkLWZg9DAJ',
     *   description: '<p>Casual and dress shirts.</p>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/categories/create-a-category | API reference}
     */
    create: (params: CategoryCreateParams, options?: RequestOptions): Promise<Category> =>
      this.request<Category>('POST', '/categories', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const category = await client.categories.update('ctg_UkLWZg9DAJ', {
     *   name: 'Apparel',
     *   meta_title: 'Apparel for every season',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/categories/update-a-category | API reference}
     */
    update: (
      id: string,
      params: CategoryUpdateParams,
      options?: RequestOptions,
    ): Promise<Category> =>
      this.request<Category>('PATCH', `/categories/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.categories.delete('ctg_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/categories/delete-a-category | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/categories/${id}`, options),

    /**
     * Move a category to a new parent and/or index within the tree.
     *
     * @example
     * ```ts
     * // Moves the category under a new parent, as its first child.
     * const category = await client.categories.reposition('ctg_gbHJdmfrXB', {
     *   new_parent_id: 'ctg_UkLWZg9DAJ',
     *   new_position: 0,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/categories/reposition-a-category | API reference}
     */
    reposition: (
      id: string,
      params: CategoryRepositionParams,
      options?: RequestOptions,
    ): Promise<Category> =>
      this.request<Category>('PATCH', `/categories/${id}/reposition`, { ...options, body: params }),

    /** Manual product membership + ordering within a category. */
    products: this.positionedProductMembership('/categories'),

    /**
     * The channels a category is published on, each with an optional
     * window. A category is visible on a channel's storefront only while it
     * and every parent category have a publication there with an open window.
     */
    publications: this.channelPublications<
      CategoryPublication,
      CategoryPublicationCreateParams,
      CategoryPublicationUpdateParams
    >('/categories'),

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.category),

    translations: this.parentScopedTranslations('/categories'),
  }

  // ============================================
  // Collections
  // ============================================

  readonly collections = {
    /**
     * @example
     * ```ts
     * const { data: collections } = await client.collections.list({
     *   name_cont: 'Sale',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/list-collections | API reference}
     */
    list: (
      params?: ListParams<CollectionFilters, CollectionSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Collection>> =>
      this.request<PaginatedResponse<Collection>>('GET', '/collections', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const collection = await client.collections.get('coll_UkLWZg9DAJ', {
     *   expand: ['rules'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/get-a-collection | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Collection> =>
      this.request<Collection>('GET', `/collections/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // An automatic collection: its products are the ones matching the rules.
     * const collection = await client.collections.create({
     *   name: 'On Sale',
     *   automatic: true,
     *   rules_match_policy: 'any',
     *   rules: [{ type: 'tag', value: 'summer', match_policy: 'contains' }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/create-a-collection | API reference}
     */
    create: (params: CollectionCreateParams, options?: RequestOptions): Promise<Collection> =>
      this.request<Collection>('POST', '/collections', { ...options, body: params }),

    /**
     * Collections are a flat list, so reordering one is a plain `position`
     * update — `acts_as_list` shifts its siblings on save and there is no
     * separate reposition action.
     *
     * @example
     * ```ts
     * const collection = await client.collections.update('coll_UkLWZg9DAJ', {
     *   name: 'Winter Sale',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/update-a-collection | API reference}
     */
    update: (
      id: string,
      params: CollectionUpdateParams,
      options?: RequestOptions,
    ): Promise<Collection> =>
      this.request<Collection>('PATCH', `/collections/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.collections.delete('coll_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/delete-a-collection | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/collections/${id}`, options),

    /**
     * Product membership + ordering within a collection. `list` covers
     * rule-matched and hand-picked members; `add` hand-picks a product (a
     * rule-matched one becomes hand-picked in place). Removing a product the
     * rules still match brings it back on regeneration: exclude it instead.
     */
    /** Each row says whether the rules matched it or it was hand-picked (`membership_source`). */
    products: this.positionedProductMembership<CollectionProduct>('/collections'),

    /**
     * The channels a collection is published on, each with an optional
     * window. A collection is visible on a channel's storefront only while
     * a publication exists and its window is open.
     */
    publications: this.channelPublications<
      CollectionPublication,
      CollectionPublicationCreateParams,
      CollectionPublicationUpdateParams
    >('/collections'),

    /**
     * Products kept out of a collection whatever its rules match or a
     * merchant picked. Deleting an exclusion brings the product back if the
     * rules still match.
     */
    exclusions: {
      /**
       * @example
       * ```ts
       * const { data: exclusions } = await client.collections.exclusions.list('coll_UkLWZg9DAJ', {
       *   expand: ['product'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/list-collection-exclusions | API reference}
       */
      list: (
        collectionId: string,
        params?: ListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<CollectionExclusion>> =>
        this.request<PaginatedResponse<CollectionExclusion>>(
          'GET',
          `/collections/${collectionId}/exclusions`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      /**
       * @example
       * ```ts
       * // Keeps the product out, whatever the rules match or a merchant picked.
       * const exclusion = await client.collections.exclusions.create('coll_UkLWZg9DAJ', {
       *   product_id: 'prod_UkLWZg9DAJ',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/exclude-a-product-from-a-collection | API reference}
       */
      create: (
        collectionId: string,
        params: CollectionExclusionCreateParams,
        options?: RequestOptions,
      ): Promise<CollectionExclusion> =>
        this.request<CollectionExclusion>('POST', `/collections/${collectionId}/exclusions`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.collections.exclusions.delete('coll_UkLWZg9DAJ', 'cexcl_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/lift-a-collection-exclusion | API reference}
       */
      delete: (collectionId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/collections/${collectionId}/exclusions/${id}`, options),
    },

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.collection),

    translations: this.parentScopedTranslations('/collections'),
  }

  /**
   * Collection rule kinds. Read-only discovery — rules themselves are written
   * through the owning collection's `rules` array on update. The list is
   * registry-driven server-side, so plugin-registered rules appear here too.
   */
  readonly collectionRules = {
    /**
     * @example
     * ```ts
     * const { data: ruleTypes } = await client.collectionRules.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/collections/list-available-collection-rule-types | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: CollectionRuleTypeDefinition[] }> =>
      this.request<{ data: CollectionRuleTypeDefinition[] }>(
        'GET',
        '/collection_rules/types',
        options,
      ),
  }

  // ============================================
  // Variants (top-level, for search/autocomplete)
  // ============================================

  readonly variants = {
    /**
     * @example
     * ```ts
     * // Every variant in the store, across all products.
     * const { data: variants } = await client.variants.list({
     *   sku_cont: 'TSHIRT',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/variants/list-variants | API reference}
     */
    list: (
      params?: ListParams<VariantFilters, VariantSort> & VariantSalesContextParams,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Variant>> =>
      this.request<PaginatedResponse<Variant>>('GET', '/variants', {
        ...options,
        params: params ? variantListQuery(params) : undefined,
      }),

    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Variant> =>
      this.request<Variant>('GET', `/variants/${id}`, {
        ...options,
        params: getParams(params),
      }),

    customFields: this.parentScopedCustomFields(CUSTOM_FIELD_OWNER_PATHS.variant),
  }

  // ============================================
  // Tax Categories
  // ============================================

  readonly productTypes = {
    /**
     * @example
     * ```ts
     * const { data: productTypes } = await client.productTypes.list({ name_cont: 'shirt' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-types/list-product-types | API reference}
     */
    list: (
      params?: ListParams<ProductTypeFilters, ProductTypeSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<ProductType>> =>
      this.request<PaginatedResponse<ProductType>>('GET', '/product_types', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const productType = await client.productTypes.get('pt_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-types/retrieve-a-product-type | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<ProductType> =>
      this.request<ProductType>('GET', `/product_types/${id}`, options),

    /**
     * @example
     * ```ts
     * // Products created with this type start with its option types and categories.
     * const productType = await client.productTypes.create({
     *   name: 'Hoodie',
     *   option_type_ids: ['opt_UkLWZg9DAJ'],
     *   category_ids: ['ctg_UkLWZg9DAJ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-types/create-a-product-type | API reference}
     */
    create: (params: ProductTypeCreateParams, options?: RequestOptions): Promise<ProductType> =>
      this.request<ProductType>('POST', '/product_types', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const productType = await client.productTypes.update('pt_UkLWZg9DAJ', {
     *   name: 'Premium T-Shirt',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-types/update-a-product-type | API reference}
     */
    update: (
      id: string,
      params: ProductTypeUpdateParams,
      options?: RequestOptions,
    ): Promise<ProductType> =>
      this.request<ProductType>('PATCH', `/product_types/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.productTypes.delete('pt_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-types/delete-a-product-type | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/product_types/${id}`, options),

    /**
     * Backfills the type's option types and categories onto the products that
     * already carry it. Additive — nothing is removed. Runs in the background;
     * the response reports how many products are affected.
     *
     * @example
     * ```ts
     * // Backfills the type's option types and categories onto products that already have it.
     * const result = await client.productTypes.applyToProducts('pt_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-types/apply-a-product-type-to-its-existing-products | API reference}
     */
    applyToProducts: (
      id: string,
      options?: RequestOptions,
    ): Promise<ProductTypeApplyToProductsResponse> =>
      this.request<ProductTypeApplyToProductsResponse>(
        'POST',
        `/product_types/${id}/apply_to_products`,
        options,
      ),
  }

  readonly taxCategories = {
    /**
     * @example
     * ```ts
     * const { data: taxCategories } = await client.taxCategories.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/list-tax-categories | API reference}
     */
    list: (
      params?: ListParams<TaxCategoryFilters, TaxCategorySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<TaxCategory>> =>
      this.request<PaginatedResponse<TaxCategory>>('GET', '/tax_categories', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<TaxCategory> =>
      this.request<TaxCategory>('GET', `/tax_categories/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const taxCategory = await client.taxCategories.create({
     *   name: 'Food',
     *   tax_code: 'PF050000',
     *   description: 'Groceries and prepared food',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/create-a-tax-category | API reference}
     */
    create: (params: TaxCategoryCreateParams, options?: RequestOptions): Promise<TaxCategory> =>
      this.request<TaxCategory>('POST', '/tax_categories', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // Making a category the default moves the flag off the previous one.
     * const taxCategory = await client.taxCategories.update('taxcat_UkLWZg9DAJ', {
     *   name: 'Apparel',
     *   is_default: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/settings/update-a-tax-category | API reference}
     */
    update: (
      id: string,
      params: TaxCategoryUpdateParams,
      options?: RequestOptions,
    ): Promise<TaxCategory> =>
      this.request<TaxCategory>('PATCH', `/tax_categories/${id}`, { ...options, body: params }),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/tax_categories/${id}`, options),
  }

  // ============================================
  // Policies — the store's legal documents
  // ============================================

  /**
   * The store's own policy documents: terms of service, privacy, returns,
   * shipping, and anything else the merchant publishes.
   *
   * Addressable by slug as well as prefixed id. A marketplace seller's
   * policies are theirs and live on the seller API, not here.
   */
  readonly policies = {
    /**
     * @example
     * ```ts
     * const { data: policies } = await client.policies.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/policies/list-policies | API reference}
     */
    list: (
      params?: ListParams<PolicyFilters, PolicySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Policy>> =>
      this.request<PaginatedResponse<Policy>>('GET', '/policies', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * // Addressable by slug as well as prefixed id.
     * const policy = await client.policies.get('returns-policy')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/policies/get-a-policy | API reference}
     */
    get: (idOrSlug: string, options?: RequestOptions): Promise<Policy> =>
      this.request<Policy>('GET', `/policies/${idOrSlug}`, options),

    /**
     * @example
     * ```ts
     * const policy = await client.policies.create({
     *   name: 'Wholesale Policy',
     *   body: '<p>Trade orders ship within five working days.</p>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/policies/create-a-policy | API reference}
     */
    create: (params: PolicyCreateParams, options?: RequestOptions): Promise<Policy> =>
      this.request<Policy>('POST', '/policies', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const policy = await client.policies.update('returns-policy', {
     *   body: '<p>Return anything unopened within 60 days.</p>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/policies/update-a-policy | API reference}
     */
    update: (
      idOrSlug: string,
      params: PolicyUpdateParams,
      options?: RequestOptions,
    ): Promise<Policy> =>
      this.request<Policy>('PATCH', `/policies/${idOrSlug}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.policies.delete('wholesale-policy')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/policies/delete-a-policy | API reference}
     */
    delete: (idOrSlug: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/policies/${idOrSlug}`, options),
  }

  // ============================================
  // Reasons — why a return, claim or refund happened
  // ============================================

  /** Why a customer sent something back. Shared by returns and exchanges. */
  readonly returnReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.returnReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/list-return-reasons | API reference}
     */
    list: (
      params?: ListParams<ReturnReasonFilters, ReturnReasonSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<ReturnReason>> =>
      this.request<PaginatedResponse<ReturnReason>>('GET', '/return_reasons', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const reason = await client.returnReasons.get('rar_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/get-a-return-reason | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<ReturnReason> =>
      this.request<ReturnReason>('GET', `/return_reasons/${id}`, options),

    /**
     * @example
     * ```ts
     * const reason = await client.returnReasons.create({
     *   name: 'Damaged in transit',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/create-a-return-reason | API reference}
     */
    create: (params: ReasonCreateParams, options?: RequestOptions): Promise<ReturnReason> =>
      this.request<ReturnReason>('POST', '/return_reasons', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const reason = await client.returnReasons.update('rar_UkLWZg9DAJ', {
     *   active: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/update-a-return-reason | API reference}
     */
    update: (
      id: string,
      params: ReasonUpdateParams,
      options?: RequestOptions,
    ): Promise<ReturnReason> =>
      this.request<ReturnReason>('PATCH', `/return_reasons/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.returnReasons.delete('rar_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/delete-a-return-reason | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/return_reasons/${id}`, options),
  }

  /** What went wrong with a delivery — damaged, missing, wrong item. */
  readonly claimReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.claimReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/list-claim-reasons | API reference}
     */
    list: (
      params?: ListParams<ClaimReasonFilters, ClaimReasonSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<ClaimReason>> =>
      this.request<PaginatedResponse<ClaimReason>>('GET', '/claim_reasons', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const reason = await client.claimReasons.get('clr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/get-a-claim-reason | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<ClaimReason> =>
      this.request<ClaimReason>('GET', `/claim_reasons/${id}`, options),

    /**
     * @example
     * ```ts
     * const reason = await client.claimReasons.create({
     *   name: 'Arrived damaged',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/create-a-claim-reason | API reference}
     */
    create: (params: ReasonCreateParams, options?: RequestOptions): Promise<ClaimReason> =>
      this.request<ClaimReason>('POST', '/claim_reasons', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const reason = await client.claimReasons.update('clr_UkLWZg9DAJ', {
     *   active: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/update-a-claim-reason | API reference}
     */
    update: (
      id: string,
      params: ReasonUpdateParams,
      options?: RequestOptions,
    ): Promise<ClaimReason> =>
      this.request<ClaimReason>('PATCH', `/claim_reasons/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.claimReasons.delete('clr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/delete-a-claim-reason | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/claim_reasons/${id}`, options),
  }

  /** Why an order was called off before it shipped. */
  readonly orderCancellationReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.orderCancellationReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/list-order-cancellation-reasons | API reference}
     */
    list: (
      params?: ListParams<OrderCancellationReasonFilters, OrderCancellationReasonSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<OrderCancellationReason>> =>
      this.request<PaginatedResponse<OrderCancellationReason>>(
        'GET',
        '/order_cancellation_reasons',
        {
          ...options,
          params: params ? transformListParams(params) : undefined,
        },
      ),

    /**
     * @example
     * ```ts
     * const reason = await client.orderCancellationReasons.get('ocr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/get-a-order-cancellation-reason | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<OrderCancellationReason> =>
      this.request<OrderCancellationReason>('GET', `/order_cancellation_reasons/${id}`, options),

    /**
     * @example
     * ```ts
     * const reason = await client.orderCancellationReasons.create({
     *   name: 'Out of stock',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/create-a-order-cancellation-reason | API reference}
     */
    create: (
      params: ReasonCreateParams,
      options?: RequestOptions,
    ): Promise<OrderCancellationReason> =>
      this.request<OrderCancellationReason>('POST', '/order_cancellation_reasons', {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * const reason = await client.orderCancellationReasons.update('ocr_UkLWZg9DAJ', {
     *   active: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/update-a-order-cancellation-reason | API reference}
     */
    update: (
      id: string,
      params: ReasonUpdateParams,
      options?: RequestOptions,
    ): Promise<OrderCancellationReason> =>
      this.request<OrderCancellationReason>('PATCH', `/order_cancellation_reasons/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.orderCancellationReasons.delete('ocr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/delete-a-order-cancellation-reason | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/order_cancellation_reasons/${id}`, options),
  }

  /**
   * Why a business buys without tax — the reasons a merchant records on a tax
   * exemption certificate. `code` is what the certificate stores and the tax
   * engine receives; `taxProviders.list()` says which codes an engine reads.
   */
  readonly taxExemptionReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.taxExemptionReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/list-tax-exemption-reasons | API reference}
     */
    list: (
      params?: ListParams<TaxExemptionReasonFilters, TaxExemptionReasonSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<TaxExemptionReason>> =>
      this.request<PaginatedResponse<TaxExemptionReason>>('GET', '/tax_exemption_reasons', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const reason = await client.taxExemptionReasons.get('txr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/get-a-tax-exemption-reason | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<TaxExemptionReason> =>
      this.request<TaxExemptionReason>('GET', `/tax_exemption_reasons/${id}`, options),

    /**
     * @example
     * ```ts
     * // `code` is what certificates record and the tax engine receives — on
     * // Avalara, an entity use code such as `G` (resale).
     * const reason = await client.taxExemptionReasons.create({
     *   name: 'Reseller (wholesale)',
     *   code: 'G',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/create-a-tax-exemption-reason | API reference}
     */
    create: (
      params: TaxExemptionReasonCreateParams,
      options?: RequestOptions,
    ): Promise<TaxExemptionReason> =>
      this.request<TaxExemptionReason>('POST', '/tax_exemption_reasons', {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * const reason = await client.taxExemptionReasons.update('txr_UkLWZg9DAJ', {
     *   active: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/update-a-tax-exemption-reason | API reference}
     */
    update: (
      id: string,
      params: TaxExemptionReasonUpdateParams,
      options?: RequestOptions,
    ): Promise<TaxExemptionReason> =>
      this.request<TaxExemptionReason>('PATCH', `/tax_exemption_reasons/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.taxExemptionReasons.delete('txr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/delete-a-tax-exemption-reason | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/tax_exemption_reasons/${id}`, options),
  }

  /**
   * Why money went back. Some rows are seeded and immutable: core looks
   * them up by name, so `can_be_deleted` is false and renaming is refused.
   */
  readonly refundReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.refundReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/list-refund-reasons | API reference}
     */
    list: (
      params?: ListParams<RefundReasonFilters, RefundReasonSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<RefundReason>> =>
      this.request<PaginatedResponse<RefundReason>>('GET', '/refund_reasons', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const reason = await client.refundReasons.get('rr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/get-a-refund-reason | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<RefundReason> =>
      this.request<RefundReason>('GET', `/refund_reasons/${id}`, options),

    /**
     * @example
     * ```ts
     * const reason = await client.refundReasons.create({
     *   name: 'Goodwill gesture',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/create-a-refund-reason | API reference}
     */
    create: (params: ReasonCreateParams, options?: RequestOptions): Promise<RefundReason> =>
      this.request<RefundReason>('POST', '/refund_reasons', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const reason = await client.refundReasons.update('rr_UkLWZg9DAJ', {
     *   active: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/update-a-refund-reason | API reference}
     */
    update: (
      id: string,
      params: ReasonUpdateParams,
      options?: RequestOptions,
    ): Promise<RefundReason> =>
      this.request<RefundReason>('PATCH', `/refund_reasons/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.refundReasons.delete('rr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/reasons/delete-a-refund-reason | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/refund_reasons/${id}`, options),
  }

  // ============================================
  // Channels (per-store distribution surfaces — online, POS, wholesale)
  // ============================================

  readonly channels = {
    /**
     * @example
     * ```ts
     * const { data: channels } = await client.channels.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/list-channels | API reference}
     */
    list: (
      params?: ListParams<ChannelFilters, ChannelSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Channel>> =>
      this.request<PaginatedResponse<Channel>>('GET', '/channels', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const channel = await client.channels.get('channel_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/get-a-channel | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Channel> =>
      this.request<Channel>('GET', `/channels/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // `code` is optional — when omitted it's derived from `name`
     * // ("Point of Sale" → "point-of-sale").
     * const channel = await client.channels.create({
     *   name: 'Point of Sale',
     *   code: 'pos',
     *   active: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/create-a-channel | API reference}
     */
    create: (params: ChannelCreateParams, options?: RequestOptions): Promise<Channel> =>
      this.request<Channel>('POST', '/channels', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const channel = await client.channels.update('channel_xxx', {
     *   name: 'Wholesale (Updated)',
     *   active: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/update-a-channel | API reference}
     */
    update: (id: string, params: ChannelUpdateParams, options?: RequestOptions): Promise<Channel> =>
      this.request<Channel>('PATCH', `/channels/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.channels.delete('channel_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/delete-a-channel | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/channels/${id}`, options),

    /**
     * Publishes the listed products on this channel. Idempotent — re-publishing
     * an already-published product is a no-op for its existing publication
     * window unless +published_at+ / +unpublished_at+ are explicitly passed.
     * Cross-store onboarding is allowed: if the caller's API key has update
     * permission on a product owned by a sibling store, that product is
     * co-published onto this channel. Products the caller can't update are
     * silently dropped.
     *
     * @example
     * ```ts
     * // Idempotent — re-publishing an already-published product updates its
     * // publication window. `published_at`/`unpublished_at` are optional:
     * // `null` (or omitted) means live immediately and never come down.
     * const { product_count } = await client.channels.addProducts('channel_xxx', {
     *   product_ids: ['prod_xxx', 'prod_yyy'],
     *   published_at: '2026-07-01T00:00:00Z',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/publish-products-on-a-channel | API reference}
     */
    addProducts: (
      id: string,
      params: ChannelAddProductsParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request<BulkProductResult>('POST', `/channels/${id}/add_products`, {
        ...options,
        body: params,
      }),

    /**
     * Unpublishes the listed products from this channel.
     *
     * @example
     * ```ts
     * const { product_count } = await client.channels.removeProducts('channel_xxx', {
     *   product_ids: ['prod_xxx', 'prod_yyy'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/unpublish-products-from-a-channel | API reference}
     */
    removeProducts: (
      id: string,
      params: ChannelRemoveProductsParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request<BulkProductResult>('POST', `/channels/${id}/remove_products`, {
        ...options,
        body: params,
      }),

    /**
     * Publishes the listed categories on this channel, with an optional
     * window. Use it to fill a channel added after the categories were
     * created. Publishing again keeps an existing window unless a new one is
     * given.
     *
     * @example
     * ```ts
     * // Fills a channel added after the categories were created. `published_at`
     * // and `unpublished_at` are optional and apply to every category listed.
     * const { count } = await client.channels.addCategories('ch_UkLWZg9DAJ', {
     *   category_ids: ['ctg_UkLWZg9DAJ', 'ctg_gbHJdmfrXB'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/publish-categories-on-a-channel | API reference}
     */
    addCategories: (
      id: string,
      params: ChannelAddCategoriesParams,
      options?: RequestOptions,
    ): Promise<BulkPublicationResult> =>
      this.request<BulkPublicationResult>('POST', `/channels/${id}/add_categories`, {
        ...options,
        body: params,
      }),

    /**
     * Unpublishes the listed categories, and their subcategories, from this channel.
     *
     * @example
     * ```ts
     * // Hides the categories, and their subcategories, on this channel.
     * const { count } = await client.channels.removeCategories('ch_UkLWZg9DAJ', {
     *   category_ids: ['ctg_UkLWZg9DAJ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/unpublish-categories-from-a-channel | API reference}
     */
    removeCategories: (
      id: string,
      params: ChannelRemoveCategoriesParams,
      options?: RequestOptions,
    ): Promise<BulkPublicationResult> =>
      this.request<BulkPublicationResult>('POST', `/channels/${id}/remove_categories`, {
        ...options,
        body: params,
      }),

    /**
     * Publishes the listed collections on this channel, with an optional
     * window. Use it to fill a channel added after the collections were
     * created.
     *
     * @example
     * ```ts
     * // Fills a channel added after the collections were created. `published_at`
     * // and `unpublished_at` are optional and apply to every collection listed.
     * const { count } = await client.channels.addCollections('ch_UkLWZg9DAJ', {
     *   collection_ids: ['coll_UkLWZg9DAJ', 'coll_gbHJdmfrXB'],
     *   published_at: '2026-12-01T08:00:00Z',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/publish-collections-on-a-channel | API reference}
     */
    addCollections: (
      id: string,
      params: ChannelAddCollectionsParams,
      options?: RequestOptions,
    ): Promise<BulkPublicationResult> =>
      this.request<BulkPublicationResult>('POST', `/channels/${id}/add_collections`, {
        ...options,
        body: params,
      }),

    /**
     * Unpublishes the listed collections from this channel.
     *
     * @example
     * ```ts
     * const { count } = await client.channels.removeCollections('ch_UkLWZg9DAJ', {
     *   collection_ids: ['coll_UkLWZg9DAJ'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/unpublish-collections-from-a-channel | API reference}
     */
    removeCollections: (
      id: string,
      params: ChannelRemoveCollectionsParams,
      options?: RequestOptions,
    ): Promise<BulkPublicationResult> =>
      this.request<BulkPublicationResult>('POST', `/channels/${id}/remove_collections`, {
        ...options,
        body: params,
      }),

    /**
     * Order routing rules — the channel's prioritized list of signals the
     * `Rules` routing strategy walks when choosing fulfillment locations.
     * Rule kinds are discovered via `client.orderRoutingRules.types()`.
     */
    orderRoutingRules: {
      /**
       * @example
       * ```ts
       * const { data: rules } = await client.channels.orderRoutingRules.list('ch_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/list-order-routing-rules-for-a-channel | API reference}
       */
      list: (
        channelId: string,
        params?: ListParams<OrderRoutingRuleFilters, OrderRoutingRuleSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<OrderRoutingRule>> =>
        this.request<PaginatedResponse<OrderRoutingRule>>(
          'GET',
          `/channels/${channelId}/order_routing_rules`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      get: (channelId: string, id: string, options?: RequestOptions): Promise<OrderRoutingRule> =>
        this.request<OrderRoutingRule>(
          'GET',
          `/channels/${channelId}/order_routing_rules/${id}`,
          options,
        ),

      /**
       * @example
       * ```ts
       * const rule = await client.channels.orderRoutingRules.create('ch_UkLWZg9DAJ', {
       *   type: 'preferred_location',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/create-an-order-routing-rule-on-a-channel | API reference}
       */
      create: (
        channelId: string,
        params: OrderRoutingRuleCreateParams,
        options?: RequestOptions,
      ): Promise<OrderRoutingRule> =>
        this.request<OrderRoutingRule>('POST', `/channels/${channelId}/order_routing_rules`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const rule = await client.channels.orderRoutingRules.update('ch_UkLWZg9DAJ', 'orule_k5nR8xLq', {
       *   active: false,
       *   position: 2,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/update-an-order-routing-rule | API reference}
       */
      update: (
        channelId: string,
        id: string,
        params: OrderRoutingRuleUpdateParams,
        options?: RequestOptions,
      ): Promise<OrderRoutingRule> =>
        this.request<OrderRoutingRule>(
          'PATCH',
          `/channels/${channelId}/order_routing_rules/${id}`,
          { ...options, body: params },
        ),

      /**
       * @example
       * ```ts
       * await client.channels.orderRoutingRules.delete('ch_UkLWZg9DAJ', 'orule_k5nR8xLq')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/delete-an-order-routing-rule | API reference}
       */
      delete: (channelId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/channels/${channelId}/order_routing_rules/${id}`, options),
    },
  }

  readonly orderRoutingRules = {
    /**
     * @example
     * ```ts
     * const { data: ruleTypes } = await client.orderRoutingRules.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/channels/list-available-order-routing-rule-types | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: ResourceTypeDefinition[] }> =>
      this.request<{ data: ResourceTypeDefinition[] }>(
        'GET',
        '/order_routing_rules/types',
        options,
      ),
  }

  /**
   * Markets — store-scoped pricing regions. Each market binds one or more
   * countries to a currency, a default locale, and a tax-display policy.
   * Drives label resolution for `Spree::PriceRules::MarketRule` and is the
   * unit that price lists target.
   */
  readonly markets = {
    /**
     * @example
     * ```ts
     * const { data: markets } = await client.markets.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/markets/list-markets | API reference}
     */
    list: (
      params?: ListParams<MarketFilters, MarketSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Market>> =>
      this.request<PaginatedResponse<Market>>('GET', '/markets', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const market = await client.markets.get('market_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/markets/get-a-market | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Market> =>
      this.request<Market>('GET', `/markets/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const market = await client.markets.create({
     *   name: 'Europe',
     *   currency: 'EUR',
     *   default_locale: 'de',
     *   supported_locales: ['de', 'en', 'fr'],
     *   tax_inclusive: true,
     *   country_codes: ['DE', 'FR', 'IT'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/markets/create-a-market | API reference}
     */
    create: (params: MarketCreateParams, options?: RequestOptions): Promise<Market> =>
      this.request<Market>('POST', '/markets', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // `country_codes` is a full-set update — the market is reconciled to match
     * // the array (adds new countries, removes ones not present). Setting
     * // `default: true` demotes the previous default market in the store.
     * const market = await client.markets.update('market_UkLWZg9DAJ', {
     *   name: 'European Union',
     *   tax_inclusive: true,
     *   country_codes: ['DE', 'FR'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/markets/update-a-market | API reference}
     */
    update: (id: string, params: MarketUpdateParams, options?: RequestOptions): Promise<Market> =>
      this.request<Market>('PATCH', `/markets/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * // Soft-deletes the market (sets `deleted_at`). The default market and the
     * // last remaining market in a store cannot be deleted — both return 422.
     * await client.markets.delete('market_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/markets/delete-a-market | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/markets/${id}`, options),
  }

  // ============================================
  // Business Entities
  // ============================================

  /**
   * The companies the store sells as. Their legal details are printed on
   * generated invoices, and each market points at one.
   */
  readonly businessEntities = {
    /**
     * @example
     * ```ts
     * const { data: businessEntities } = await client.businessEntities.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/business-entities/list-business-entities | API reference}
     */
    list: (
      params?: ListParams<BusinessEntityFilters, BusinessEntitySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<BusinessEntity>> =>
      this.request<PaginatedResponse<BusinessEntity>>('GET', '/business_entities', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const businessEntity = await client.businessEntities.get('bent_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/business-entities/get-a-business-entity | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<BusinessEntity> =>
      this.request<BusinessEntity>('GET', `/business_entities/${id}`, options),

    /**
     * @example
     * ```ts
     * const businessEntity = await client.businessEntities.create({
     *   name: 'Northwind France SAS',
     *   registration_number: '552 100 554 RCS Paris',
     *   invoice_number_format: 'FA-{year}-{number}',
     *   consumer_document: 'receipt',
     *   address: {
     *     address1: '12 rue de la Paix',
     *     city: 'Paris',
     *     postal_code: '75002',
     *     country_code: 'FR',
     *   },
     *   tax_identifiers: [{ kind: 'eu_vat', value: 'FR40303265045' }],
     *   external_references: { avalara: 'NORTHWINDFR' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/business-entities/create-a-business-entity | API reference}
     */
    create: (
      params: BusinessEntityCreateParams,
      options?: RequestOptions,
    ): Promise<BusinessEntity> =>
      this.request<BusinessEntity>('POST', '/business_entities', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const businessEntity = await client.businessEntities.update('bent_UkLWZg9DAJ', {
     *   registration_number: 'HRB 123456',
     *   default: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/business-entities/update-a-business-entity | API reference}
     */
    update: (
      id: string,
      params: BusinessEntityUpdateParams,
      options?: RequestOptions,
    ): Promise<BusinessEntity> =>
      this.request<BusinessEntity>('PATCH', `/business_entities/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.businessEntities.delete('bent_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/business-entities/delete-a-business-entity | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/business_entities/${id}`, options),
  }

  // ============================================
  // Product Feeds
  // ============================================

  /**
   * The store's catalog as files a shopping service reads, generated in the
   * background. Expand `files` for the address and state of each one.
   */
  readonly dataFeeds = {
    /**
     * @example
     * ```ts
     * const { data: dataFeeds } = await client.dataFeeds.list({ expand: ['files'] })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-feeds/list-product-feeds | API reference}
     */
    list: (
      params?: ListParams<DataFeedFilters, DataFeedSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DataFeed>> =>
      this.request<PaginatedResponse<DataFeed>>('GET', '/data_feeds', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * The feed types the store can create.
     *
     * @example
     * ```ts
     * const { data: types } = await client.dataFeeds.types()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-feeds/list-product-feed-types | API reference}
     */
    types: (options?: RequestOptions): Promise<{ data: DataFeedType[] }> =>
      this.request<{ data: DataFeedType[] }>('GET', '/data_feeds/types', options),

    /**
     * @example
     * ```ts
     * const dataFeed = await client.dataFeeds.get('df_UkLWZg9DAJ', { expand: ['files'] })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-feeds/get-a-product-feed | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<DataFeed> =>
      this.request<DataFeed>('GET', `/data_feeds/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const dataFeed = await client.dataFeeds.create({
     *   type: 'google',
     *   name: 'Google Shopping',
     *   slug: 'google-shopping',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-feeds/create-a-product-feed | API reference}
     */
    create: (params: DataFeedCreateParams, options?: RequestOptions): Promise<DataFeed> =>
      this.request<DataFeed>('POST', '/data_feeds', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const dataFeed = await client.dataFeeds.update('df_UkLWZg9DAJ', {
     *   active: false,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-feeds/update-a-product-feed | API reference}
     */
    update: (
      id: string,
      params: DataFeedUpdateParams,
      options?: RequestOptions,
    ): Promise<DataFeed> =>
      this.request<DataFeed>('PATCH', `/data_feeds/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.dataFeeds.delete('df_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-feeds/delete-a-product-feed | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/data_feeds/${id}`, options),

    /**
     * Generates the feed's files again in the background. The current files
     * are served until the new ones are ready.
     *
     * @example
     * ```ts
     * const dataFeed = await client.dataFeeds.regenerate('df_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/product-feeds/regenerate-a-product-feed | API reference}
     */
    regenerate: (id: string, options?: RequestOptions): Promise<DataFeed> =>
      this.request<DataFeed>('POST', `/data_feeds/${id}/regenerate`, options),
  }

  // ============================================
  // Stock Locations
  // ============================================

  readonly stockLocations = {
    /**
     * @example
     * ```ts
     * const { data: stockLocations } = await client.stockLocations.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-locations/list-stock-locations | API reference}
     */
    list: (
      params?: ListParams<StockLocationFilters, StockLocationSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<StockLocation>> =>
      this.request<PaginatedResponse<StockLocation>>('GET', '/stock_locations', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const stockLocation = await client.stockLocations.get('sloc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-locations/get-a-stock-location | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<StockLocation> =>
      this.request<StockLocation>('GET', `/stock_locations/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const stockLocation = await client.stockLocations.create({
     *   name: 'Brooklyn warehouse',
     *   kind: 'warehouse',
     *   country_code: 'US',
     *   state_code: 'NY',
     *   city: 'Brooklyn',
     *   zipcode: '11201',
     *   pickup_enabled: true,
     *   pickup_stock_policy: 'local',
     *   pickup_ready_in_minutes: 60,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-locations/create-a-stock-location | API reference}
     */
    create: (params: StockLocationCreateParams, options?: RequestOptions): Promise<StockLocation> =>
      this.request<StockLocation>('POST', '/stock_locations', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const stockLocation = await client.stockLocations.update('sloc_UkLWZg9DAJ', {
     *   pickup_enabled: true,
     *   pickup_ready_in_minutes: 45,
     *   pickup_instructions: 'Enter through the back door, ring the bell.',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-locations/update-a-stock-location | API reference}
     */
    update: (
      id: string,
      params: StockLocationUpdateParams,
      options?: RequestOptions,
    ): Promise<StockLocation> =>
      this.request<StockLocation>('PATCH', `/stock_locations/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.stockLocations.delete('sloc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-locations/delete-a-stock-location | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/stock_locations/${id}`, options),
  }

  // ============================================
  // Stock Levels
  // ============================================

  readonly stockLevels = {
    /**
     * @example
     * ```ts
     * // One row per variant per location: on hand, committed, reserved, available
     * // and incoming, with the variant and location named flat on the row.
     * const { data: stockLevels } = await client.stockLevels.list({
     *   stock_location_id_eq: 'sloc_xxx',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock/list-stock-levels | API reference}
     */
    list: (
      params?: ListParams<StockLevelFilters, StockLevelSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<StockLevel>> =>
      this.request<PaginatedResponse<StockLevel>>('GET', '/stock_levels', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<StockLevel> =>
      this.request<StockLevel>('GET', `/stock_levels/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * // Sets the count the shelf should end at; the difference is recorded in the stock history.
     * const stockLevel = await client.stockLevels.update('sl_UkLWZg9DAJ', {
     *   count_on_hand: 42,
     *   reason: 'Cycle count',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock/update-a-stock-level | API reference}
     */
    update: (
      id: string,
      params: StockLevelUpdateParams,
      options?: RequestOptions,
    ): Promise<StockLevel> =>
      this.request<StockLevel>('PATCH', `/stock_levels/${id}`, { ...options, body: params }),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/stock_levels/${id}`, options),

    /**
     * Sets stock levels for many (variant, location) pairs at once — what a
     * warehouse feed posts on a schedule. Rows name their variant and location
     * either by Spree id or by an external reference, so a feed can use the
     * keys it already holds.
     *
     * Each change is recorded as a stock movement, so the history stays
     * intact. Response is `{ stock_level_count }`.
     *
     * @example
     * ```ts
     * const { stock_level_count } = await client.stockLevels.bulkUpsert({
     *   stock_levels: [
     *     {
     *       variant_id: 'variant_xxx',
     *       stock_location_id: 'sloc_xxx',
     *       count_on_hand: 42,
     *     },
     *   ],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock/bulk-upsert-stock-levels | API reference}
     */
    bulkUpsert: (
      params: StockLevelBulkUpsertParams,
      options?: RequestOptions,
    ): Promise<{ stock_level_count: number }> =>
      this.request('POST', '/stock_levels/bulk_upsert', { ...options, body: params }),
  }

  // ============================================
  // Stock Movements
  // ============================================

  // Read-only: a movement records something that already happened to stock.
  // Reversing one means writing its counterpart through the resource that
  // caused it.
  readonly stockMovements = {
    /**
     * @example
     * ```ts
     * const { data: stockMovements } = await client.stockMovements.list({
     *   kind_eq: 'allocated',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-movements/list-stock-movements | API reference}
     */
    list: (
      params?: ListParams<StockMovementFilters, StockMovementSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<StockMovement>> =>
      this.request<PaginatedResponse<StockMovement>>('GET', '/stock_movements', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const stockMovement = await client.stockMovements.get('sm_k5nR8xLq')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-movements/get-a-stock-movement | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<StockMovement> =>
      this.request<StockMovement>('GET', `/stock_movements/${id}`, {
        ...options,
        params: getParams(params),
      }),
  }

  // ============================================
  // Stock Reservations
  // ============================================

  /**
   * Stock held for orders being checked out, so it cannot be sold twice
   * before they complete or the hold expires. Read-only: holds are placed and
   * released by checkout.
   */
  readonly stockReservations = {
    /**
     * @example
     * ```ts
     * // Stock held for checkouts in progress, soonest to expire first.
     * const { data: reservations } = await client.stockReservations.list({
     *   sort: 'expires_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock/list-stock-reservations | API reference}
     */
    list: (
      params?: ListParams<StockReservationFilters, StockReservationSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<StockReservation>> =>
      this.request<PaginatedResponse<StockReservation>>('GET', '/stock_reservations', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),
  }

  // ============================================
  // Stock Transfers
  // ============================================

  /**
   * Stock moving between two of the merchant's own warehouses. A transfer is a
   * trip: `create` records a plan, `markInTransit` takes the units off the
   * source shelf, and each delivery the destination counts in is a stock
   * receipt (`stockReceipts.create`). Receiving from a supplier is a purchase
   * order, not a transfer.
   */
  readonly stockTransfers = {
    /**
     * @example
     * ```ts
     * const { data: transfers } = await client.stockTransfers.list({
     *   open: true,
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/list-stock-transfers | API reference}
     */
    list: (
      params?: ListParams<StockTransferFilters, StockTransferSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<StockTransfer>> =>
      this.request<PaginatedResponse<StockTransfer>>('GET', '/stock_transfers', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const transfer = await client.stockTransfers.get('st_1234567890', {
     *   expand: ['items'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/get-a-stock-transfer | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<StockTransfer> =>
      this.request<StockTransfer>('GET', `/stock_transfers/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * Persists a draft. Nothing moves until `markInTransit`.
     *
     * @example
     * ```ts
     * // A draft: nothing moves until the transfer is marked in transit.
     * const stockTransfer = await client.stockTransfers.create({
     *   source_location_id: 'sloc_1234567890',
     *   destination_location_id: 'sloc_0987654321',
     *   reference: 'Weekly restock',
     *   items: [{ variant_id: 'variant_1234567890', quantity_shipped: 10 }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/create-a-stock-transfer | API reference}
     */
    create: (params: StockTransferCreateParams, options?: RequestOptions): Promise<StockTransfer> =>
      this.request<StockTransfer>('POST', '/stock_transfers', { ...options, body: params }),

    /**
     * Drafts only: past that, what is in the box is a matter of record.
     *
     * @example
     * ```ts
     * // Drafts only. Sending `items` replaces every line on the transfer.
     * const transfer = await client.stockTransfers.update('st_1234567890', {
     *   reference: 'Restock east coast',
     *   items: [{ variant_id: 'variant_1234567890', quantity_shipped: 24 }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/update-a-stock-transfer | API reference}
     */
    update: (
      id: string,
      params: StockTransferUpdateParams,
      options?: RequestOptions,
    ): Promise<StockTransfer> =>
      this.request<StockTransfer>('PATCH', `/stock_transfers/${id}`, { ...options, body: params }),

    /**
     * Drafts only: anything that has shipped is cancelled, not deleted.
     *
     * @example
     * ```ts
     * // Drafts only: a transfer that has shipped is cancelled instead.
     * await client.stockTransfers.delete('st_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/delete-a-stock-transfer | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/stock_transfers/${id}`, options),

    /**
     * Freezes the lines without taking anything off the shelf.
     *
     * @example
     * ```ts
     * // Freezes the lines; nothing leaves the source shelf until the transfer is sent.
     * const transfer = await client.stockTransfers.markReady('st_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/mark-a-transfer-ready-to-ship | API reference}
     */
    markReady: (id: string, options?: RequestOptions): Promise<StockTransfer> =>
      this.request<StockTransfer>('PATCH', `/stock_transfers/${id}/mark_ready`, options),

    /**
     * The van has left: writes the source's `shipped` movements. Pass
     * `force` to ship anyway when the shelf cannot cover it.
     *
     * @example
     * ```ts
     * // The units leave the source warehouse here.
     * const stockTransfer = await client.stockTransfers.markInTransit('st_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/send-a-transfer | API reference}
     */
    markInTransit: (
      id: string,
      params?: StockTransferMarkInTransitParams,
      options?: RequestOptions,
    ): Promise<StockTransfer> =>
      this.request<StockTransfer>('PATCH', `/stock_transfers/${id}/mark_in_transit`, {
        ...options,
        body: params,
      }),

    /**
     * Unfreezes a ready-to-ship transfer; nothing has left the source yet.
     *
     * @example
     * ```ts
     * // Nothing has left the source yet, so the lines can be changed again.
     * const stockTransfer = await client.stockTransfers.markDraft('st_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/take-a-transfer-back-to-draft | API reference}
     */
    markDraft: (id: string, options?: RequestOptions): Promise<StockTransfer> =>
      this.request<StockTransfer>('PATCH', `/stock_transfers/${id}/mark_draft`, options),
    /**
     * Ends a partially received transfer whose missing units are not going to
     * turn up. Nothing moves; the outstanding count stays on each line.
     *
     * @example
     * ```ts
     * // The missing units are not going to turn up: keep what arrived, record why.
     * const stockTransfer = await client.stockTransfers.close('st_1234567890', {
     *   reason: 'Two fell off the van',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/close-a-transfer-short | API reference}
     */
    close: (
      id: string,
      params?: ReceivableCloseParams,
      options?: RequestOptions,
    ): Promise<StockTransfer> =>
      this.request<StockTransfer>('PATCH', `/stock_transfers/${id}/close`, {
        ...options,
        body: params,
      }),
    /**
     * The deliveries the destination counted in. Creating one is how a
     * transfer is received: this delivery's counts, accepted and refused,
     * per line — a second box adds to the first.
     */
    stockReceipts: {
      /**
       * @example
       * ```ts
       * // Every delivery the destination counted in.
       * const { data: stockReceipts } = await client.stockTransfers.stockReceipts.list('st_1234567890', {
       *   expand: ['items'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/list-the-deliveries-counted-in-against-a-transfer | API reference}
       */
      list: (
        stockTransferId: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<PaginatedResponse<StockReceipt>> =>
        this.request<PaginatedResponse<StockReceipt>>(
          'GET',
          `/stock_transfers/${stockTransferId}/stock_receipts`,
          { ...options, params: getParams(params) },
        ),
      get: (
        stockTransferId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<StockReceipt> =>
        this.request<StockReceipt>(
          'GET',
          `/stock_transfers/${stockTransferId}/stock_receipts/${id}`,
          { ...options, params: getParams(params) },
        ),
      /**
       * @example
       * ```ts
       * // Partial receipt is the normal case: ten left, eight arrived intact and two
       * // crushed. Refused units are recorded, never stocked.
       * const stockReceipt = await client.stockTransfers.stockReceipts.create('st_1234567890', {
       *   items: [
       *     {
       *       id: 'sti_1234567890',
       *       quantity_accepted: 8,
       *       quantity_rejected: 2,
       *       rejection_reason: 'damaged',
       *     },
       *   ],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/count-a-delivery-in | API reference}
       */
      create: (
        stockTransferId: string,
        params?: StockReceiptCreateParams,
        options?: RequestOptions,
      ): Promise<StockReceipt> =>
        this.request<StockReceipt>('POST', `/stock_transfers/${stockTransferId}/stock_receipts`, {
          ...options,
          body: params,
        }),
    },
    /**
     * @example
     * ```ts
     * // Once units have left the source, say whether they come back or are written off.
     * const transfer = await client.stockTransfers.cancel('st_1234567890', {
     *   on_in_transit: 'write_off',
     *   reason: 'Lost in transit',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/stock-transfers/cancel-a-stock-transfer | API reference}
     */
    cancel: (
      id: string,
      params?: StockTransferCancelParams,
      options?: RequestOptions,
    ): Promise<StockTransfer> =>
      this.request<StockTransfer>('PATCH', `/stock_transfers/${id}/cancel`, {
        ...options,
        body: params,
      }),
  }

  // ============================================
  // Suppliers
  // ============================================

  /** The merchant's supplier address book. */
  readonly suppliers = {
    /**
     * @example
     * ```ts
     * const { data: suppliers } = await client.suppliers.list({ search: 'Acme' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/suppliers/list-suppliers | API reference}
     */
    list: (
      params?: ListParams<SupplierFilters, SupplierSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Supplier>> =>
      this.request<PaginatedResponse<Supplier>>('GET', '/suppliers', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const supplier = await client.suppliers.get('sup_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/suppliers/get-a-supplier | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Supplier> =>
      this.request<Supplier>('GET', `/suppliers/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const supplier = await client.suppliers.create({
     *   name: 'Acme Wholesale',
     *   contact_name: 'Dana Okafor',
     *   email: 'sales@acme.test',
     *   city: 'Brooklyn',
     *   country_code: 'US',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/suppliers/create-a-supplier | API reference}
     */
    create: (params: SupplierCreateParams, options?: RequestOptions): Promise<Supplier> =>
      this.request<Supplier>('POST', '/suppliers', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const supplier = await client.suppliers.update('sup_1234567890', {
     *   contact_name: 'Jordan Lee',
     *   email: 'orders@acme-supply.com',
     *   phone: '+1 555 0100',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/suppliers/update-a-supplier | API reference}
     */
    update: (
      id: string,
      params: SupplierUpdateParams,
      options?: RequestOptions,
    ): Promise<Supplier> =>
      this.request<Supplier>('PATCH', `/suppliers/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.suppliers.delete('sup_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/suppliers/delete-a-supplier | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/suppliers/${id}`, options),
  }

  // ============================================
  // Purchase Orders
  // ============================================

  /**
   * Goods bought from a supplier. Ordered units never count toward
   * availability: nothing reaches the shelf until a delivery is booked in as
   * a stock receipt (`stockReceipts.create`).
   */
  readonly purchaseOrders = {
    /**
     * @example
     * ```ts
     * const { data: purchaseOrders } = await client.purchaseOrders.list({
     *   status_eq: 'ordered',
     *   expand: ['supplier'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/list-purchase-orders | API reference}
     */
    list: (
      params?: ListParams<PurchaseOrderFilters, PurchaseOrderSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<PurchaseOrder>> =>
      this.request<PaginatedResponse<PurchaseOrder>>('GET', '/purchase_orders', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const purchaseOrder = await client.purchaseOrders.get('po_1234567890', {
     *   expand: ['items', 'supplier'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/get-a-purchase-order | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<PurchaseOrder> =>
      this.request<PurchaseOrder>('GET', `/purchase_orders/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const purchaseOrder = await client.purchaseOrders.create({
     *   supplier_id: 'sup_1234567890',
     *   destination_location_id: 'sloc_1234567890',
     *   expected_at: '2026-10-01',
     *   items: [{ variant_id: 'variant_1234567890', quantity_ordered: 100, unit_cost: '12.50' }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/create-a-purchase-order | API reference}
     */
    create: (params: PurchaseOrderCreateParams, options?: RequestOptions): Promise<PurchaseOrder> =>
      this.request<PurchaseOrder>('POST', '/purchase_orders', { ...options, body: params }),

    /**
     * Drafts only: a placed order is a matter of record with the supplier.
     *
     * @example
     * ```ts
     * // Drafts only. Sending `items` replaces every line on the order.
     * const purchaseOrder = await client.purchaseOrders.update('po_1234567890', {
     *   expected_at: '2026-10-15',
     *   reference: 'ACME-88412',
     *   items: [{ variant_id: 'variant_1234567890', quantity_ordered: 120, unit_cost: '12.50' }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/update-a-purchase-order | API reference}
     */
    update: (
      id: string,
      params: PurchaseOrderUpdateParams,
      options?: RequestOptions,
    ): Promise<PurchaseOrder> =>
      this.request<PurchaseOrder>('PATCH', `/purchase_orders/${id}`, { ...options, body: params }),

    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/purchase_orders/${id}`, options),

    /**
     * Sends the order: freezes the lines and starts the expected-date clock.
     *
     * @example
     * ```ts
     * // Sends the order to the supplier: the lines freeze and the expected date starts counting.
     * const purchaseOrder = await client.purchaseOrders.markOrdered('po_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/place-the-order-with-the-supplier | API reference}
     */
    markOrdered: (id: string, options?: RequestOptions): Promise<PurchaseOrder> =>
      this.request<PurchaseOrder>('PATCH', `/purchase_orders/${id}/mark_ordered`, options),

    /**
     * Reopens a placed order for editing, while no delivery has been booked.
     *
     * @example
     * ```ts
     * // Only while no delivery has been booked against it.
     * const purchaseOrder = await client.purchaseOrders.markDraft('po_1234567890')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/take-an-order-back-to-draft | API reference}
     */
    markDraft: (id: string, options?: RequestOptions): Promise<PurchaseOrder> =>
      this.request<PurchaseOrder>('PATCH', `/purchase_orders/${id}/mark_draft`, options),
    /**
     * Ends a partially received order whose balance the supplier will not
     * deliver. What arrived stays; the outstanding count stays on each line.
     *
     * @example
     * ```ts
     * // The supplier will not send the balance: keep what arrived, record why.
     * const purchaseOrder = await client.purchaseOrders.close('po_1234567890', {
     *   reason: 'Supplier out of stock',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/close-an-order-short | API reference}
     */
    close: (
      id: string,
      params?: ReceivableCloseParams,
      options?: RequestOptions,
    ): Promise<PurchaseOrder> =>
      this.request<PurchaseOrder>('PATCH', `/purchase_orders/${id}/close`, {
        ...options,
        body: params,
      }),
    /**
     * The deliveries booked against an order. Creating one is how an order is
     * received: this delivery's counts, accepted and refused, per line, at
     * the line's cost — a second delivery adds to the first.
     */
    stockReceipts: {
      /**
       * @example
       * ```ts
       * // Every delivery booked against the order, with its lines.
       * const { data: stockReceipts } = await client.purchaseOrders.stockReceipts.list('po_1234567890', {
       *   expand: ['items'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/list-the-deliveries-booked-against-an-order | API reference}
       */
      list: (
        purchaseOrderId: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<PaginatedResponse<StockReceipt>> =>
        this.request<PaginatedResponse<StockReceipt>>(
          'GET',
          `/purchase_orders/${purchaseOrderId}/stock_receipts`,
          { ...options, params: getParams(params) },
        ),
      get: (
        purchaseOrderId: string,
        id: string,
        params?: { expand?: string[] },
        options?: RequestOptions,
      ): Promise<StockReceipt> =>
        this.request<StockReceipt>(
          'GET',
          `/purchase_orders/${purchaseOrderId}/stock_receipts/${id}`,
          { ...options, params: getParams(params) },
        ),
      /**
       * @example
       * ```ts
       * // This delivery's counts, not running totals: 58 accepted, 2 refused as
       * // damaged. A second delivery adds to the first. Omit `items` to book in
       * // everything still outstanding, intact.
       * const stockReceipt = await client.purchaseOrders.stockReceipts.create('po_1234567890', {
       *   reference: 'DN-4471',
       *   items: [
       *     {
       *       id: 'poi_1234567890',
       *       quantity_accepted: 58,
       *       quantity_rejected: 2,
       *       rejection_reason: 'damaged',
       *     },
       *   ],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/book-in-a-delivery | API reference}
       */
      create: (
        purchaseOrderId: string,
        params?: StockReceiptCreateParams,
        options?: RequestOptions,
      ): Promise<StockReceipt> =>
        this.request<StockReceipt>('POST', `/purchase_orders/${purchaseOrderId}/stock_receipts`, {
          ...options,
          body: params,
        }),
    },
    /**
     * @example
     * ```ts
     * const purchaseOrder = await client.purchaseOrders.cancel('po_1234567890', {
     *   reason: 'Supplier discontinued the line',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/purchase-orders/cancel-a-purchase-order | API reference}
     */
    cancel: (
      id: string,
      params?: PurchaseOrderCancelParams,
      options?: RequestOptions,
    ): Promise<PurchaseOrder> =>
      this.request<PurchaseOrder>('PATCH', `/purchase_orders/${id}/cancel`, {
        ...options,
        body: params,
      }),
  }

  // ============================================
  // Countries
  // ============================================

  readonly countries = {
    list: (
      params?: ListParams & Record<string, unknown>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Country>> =>
      this.request<PaginatedResponse<Country>>('GET', '/countries', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      iso: CodeInput<CountryCode>,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Country> =>
      this.request<Country>('GET', `/countries/${iso}`, {
        ...options,
        params: getParams(params),
      }),
  }

  // ============================================
  // Files
  // ============================================

  /**
   * Uploading the files other endpoints use — product media, imports, logos,
   * documents. Each upload returns a `signed_id`: pass it unchanged to the
   * endpoint that uses the file (`signed_id`, `avatar_signed_id`,
   * `attachment_signed_id`, …) within a day, after which it expires.
   */
  readonly files = {
    /**
     * Creates an upload. JSON metadata returns `upload`, the storage target to
     * send the bytes to; a `FormData` body with a `file` part stores the bytes
     * directly and returns `upload: null`. `upload()` does both steps for you.
     *
     * @example
     * ```ts
     * // Returns where to send the bytes: send the file to `upload.url` with
     * // `upload.method` and `upload.headers`, then pass `signed_id` to the
     * // endpoint that uses it.
     * // `client.files.upload(file)` does both steps for you.
     * const { signed_id, upload } = await client.files.create({
     *   filename: 'products.csv',
     *   content_type: 'text/csv',
     *   byte_size: 48213,
     *   checksum: 'XrY7u+Ae7tCTyyK7j1rNww==',
     *   visibility: 'private',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/files/upload-a-file | API reference}
     */
    create: (
      params: FileUploadCreateParams | FormData,
      options?: RequestOptions,
    ): Promise<FileUpload> =>
      this.request<FileUpload>('POST', '/files', { ...options, body: params }),

    /**
     * Uploads a file and resolves to the response; its `signed_id` is what the
     * endpoint that uses the file takes. Pass `visibility: 'private'` for
     * documents, imports and digital products.
     *
     * @example
     * ```ts
     * declare const file: Blob
     *
     * const upload = await client.files.upload(file, { visibility: 'private' })
     * const document = await client.orders.documents.create('or_UkLWZg9DAJ', {
     *   label: 'Technical specification',
     *   customer_visible: true,
     *   file_signed_id: upload.signed_id,
     * })
     * ```
     */
    upload: (
      file: Blob,
      options: UploadFileOptions = {},
      requestOptions?: RequestOptions,
    ): Promise<FileUpload> =>
      uploadFile((body) => this.files.create(body, requestOptions), file, options),
  }

  // ============================================
  // Staff (admin users with role assignment on the current store)
  // ============================================

  readonly adminUsers = {
    /**
     * @example
     * ```ts
     * const { data: staff } = await client.adminUsers.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/list-staff | API reference}
     */
    list: (
      params?: ListParams<AdminUserFilters, AdminUserSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<AdminUser>> =>
      this.request<PaginatedResponse<AdminUser>>('GET', '/admin_users', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const staff = await client.adminUsers.get('admin_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/show-a-staff-member | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<AdminUser> =>
      this.request<AdminUser>('GET', `/admin_users/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const staff = await client.adminUsers.update('admin_xxx', {
     *   first_name: 'Ada',
     *   role_ids: ['role_xxx'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/update-a-staff-member | API reference}
     */
    update: (
      id: string,
      params: AdminUserUpdateParams,
      options?: RequestOptions,
    ): Promise<AdminUser> =>
      this.request<AdminUser>('PATCH', `/admin_users/${id}`, { ...options, body: params }),

    /**
     * Removes the user's role assignments on the current store. The account is
     * preserved — the user keeps access to any other stores. Mirrors the
     * legacy "remove from staff" behaviour rather than the legacy controller's
     * hard delete.
     *
     * @example
     * ```ts
     * await client.adminUsers.delete('admin_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/remove-a-staff-member-from-this-store | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/admin_users/${id}`, options),
  }

  // ============================================
  // Invitations (pending staff invitations)
  // ============================================

  readonly invitations = {
    /**
     * @example
     * ```ts
     * const { data: invitations } = await client.invitations.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/list-invitations | API reference}
     */
    list: (
      params?: ListParams<InvitationFilters, InvitationSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Invitation>> =>
      this.request<PaginatedResponse<Invitation>>('GET', '/invitations', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<Invitation> =>
      this.request<Invitation>('GET', `/invitations/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const invitation = await client.invitations.create({
     *   email: 'ada@example.com',
     *   role_id: 'role_xxx',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/create-an-invitation | API reference}
     */
    create: (params: InvitationCreateParams, options?: RequestOptions): Promise<Invitation> =>
      this.request<Invitation>('POST', '/invitations', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.invitations.delete('inv_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/revoke-an-invitation | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/invitations/${id}`, options),

    /**
     * Issues a fresh token + email for a pending invitation.
     *
     * @example
     * ```ts
     * const invitation = await client.invitations.resend('inv_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/resend-an-invitation | API reference}
     */
    resend: (id: string, options?: RequestOptions): Promise<Invitation> =>
      this.request<Invitation>('PATCH', `/invitations/${id}/resend`, options),

    /**
     * The acceptance link of a pending invitation. It carries the token, so it
     * needs write access to staff and the right to grant the invitation's role.
     *
     * @example
     * ```ts
     * const { acceptance_url } = await client.invitations.acceptanceLink('inv_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/get-an-invitation-acceptance-link | API reference}
     */
    acceptanceLink: (id: string, options?: RequestOptions): Promise<InvitationAcceptanceLink> =>
      this.request<InvitationAcceptanceLink>('GET', `/invitations/${id}/acceptance_link`, options),
  }

  // ============================================
  // API Keys (publishable + secret)
  // ============================================

  /**
   * OAuth 2.1 consent, for the screen a merchant approves when an agent or an
   * app asks for access to the store.
   *
   * `authorization` describes what is being asked for; `approve` and `deny`
   * both answer with the `redirect_uri` the browser should then be sent to.
   * These require a signed-in admin: a secret key authenticates but is not a
   * person, so it can never grant authority on someone's behalf.
   */
  readonly oauth = {
    /**
     * @example
     * ```ts
     * const request = await client.oauth.authorization({
     *   client_id: 'abc123',
     *   redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
     *   response_type: 'code',
     *   scope: 'read_products write_orders',
     *   code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
     *   code_challenge_method: 'S256',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/describe-what-a-client-is-asking-for | API reference}
     */
    authorization: (
      params: OauthAuthorizationParams,
      options?: RequestOptions,
    ): Promise<OauthConsentRequest> =>
      this.request<OauthConsentRequest>('GET', '/oauth/authorize', {
        ...options,
        // The authorization request is a flat set of strings by construction,
        // so it travels as query params untouched — no Ransack wrapping, and
        // nothing re-derived on the way.
        params: { ...params } as Record<string, string | undefined>,
      }),

    /**
     * @example
     * ```ts
     * const redirect = await client.oauth.approve({
     *   client_id: 'abc123',
     *   redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
     *   response_type: 'code',
     *   scope: 'read_products',
     *   code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
     *   code_challenge_method: 'S256',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/approve-a-request | API reference}
     */
    approve: (params: OauthAuthorizationParams, options?: RequestOptions): Promise<OauthRedirect> =>
      this.request<OauthRedirect>('POST', '/oauth/authorize', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const redirect = await client.oauth.deny({
     *   client_id: 'abc123',
     *   redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
     *   response_type: 'code',
     *   scope: 'read_products',
     *   code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
     *   code_challenge_method: 'S256',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/turn-a-request-down | API reference}
     */
    deny: (params: OauthAuthorizationParams, options?: RequestOptions): Promise<OauthRedirect> =>
      this.request<OauthRedirect>('DELETE', '/oauth/authorize', { ...options, body: params }),

    /** The OAuth clients registered against this store. */
    applications: {
      /**
       * @example
       * ```ts
       * const { data: applications } = await client.oauth.applications.list()
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/list-connected-applications | API reference}
       */
      list: (
        params?: ListParams & Record<string, unknown>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<OauthApplication>> =>
        this.request<PaginatedResponse<OauthApplication>>('GET', '/oauth/applications', {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @example
       * ```ts
       * const application = await client.oauth.applications.create({
       *   name: 'Claude',
       *   redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/register-an-application | API reference}
       */
      create: (
        params: { name: string; redirect_uri: string },
        options?: RequestOptions,
      ): Promise<OauthApplication> =>
        this.request<OauthApplication>('POST', '/oauth/applications', {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const application = await client.oauth.applications.update('oap_UkLWZg9DAJ', {
       *   name: 'Claude Desktop',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/update-an-application | API reference}
       */
      update: (
        id: string,
        params: Partial<{ name: string; redirect_uri: string }>,
        options?: RequestOptions,
      ): Promise<OauthApplication> =>
        this.request<OauthApplication>('PATCH', `/oauth/applications/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * Removes the registration, and every grant and token with it.
       *
       * @example
       * ```ts
       * await client.oauth.applications.delete('oap_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/remove-an-application | API reference}
       */
      delete: (id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/oauth/applications/${id}`, options ?? {}),

      /**
       * The live access a connected client holds, one entry per person who
       * connected it. A store registers a client once and everyone connects
       * to that same registration, so this is who is actually connected.
       */
      tokens: {
        /**
         * @example
         * ```ts
         * const { data: connections } = await client.oauth.applications.tokens.list('oap_UkLWZg9DAJ', {
         *   expand: ['owner'],
         * })
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/list-who-is-connected | API reference}
         */
        list: (
          applicationId: string,
          params?: ListParams,
          options?: RequestOptions,
        ): Promise<PaginatedResponse<OauthAccessToken>> =>
          this.request<PaginatedResponse<OauthAccessToken>>(
            'GET',
            `/oauth/applications/${applicationId}/tokens`,
            { ...(options ?? {}), params: params ? transformListParams(params) : undefined },
          ),

        /**
         * Revokes one person's access, leaving their colleagues connected.
         *
         * @example
         * ```ts
         * await client.oauth.applications.tokens.delete('oap_UkLWZg9DAJ', 'oat_gbHJdmfrXB')
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/oauth/revoke-one-persons-access | API reference}
         */
        delete: (applicationId: string, id: string, options?: RequestOptions): Promise<void> =>
          this.request<void>(
            'DELETE',
            `/oauth/applications/${applicationId}/tokens/${id}`,
            options ?? {},
          ),
      },
    },
  }

  readonly apiKeys = {
    /**
     * @example
     * ```ts
     * const { data: keys } = await client.apiKeys.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/api-keys/list-api-keys | API reference}
     */
    list: (
      params?: ListParams<ApiKeyFilters, ApiKeySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<ApiKey>> =>
      this.request<PaginatedResponse<ApiKey>>('GET', '/api_keys', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const key = await client.apiKeys.get('key_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/api-keys/show-an-api-key | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<ApiKey> =>
      this.request<ApiKey>('GET', `/api_keys/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * Describes the key that authenticated this request, including its live
     * scopes — useful to show the real, current authority of a secret key
     * (e.g. after a scope change) rather than a cached snapshot. Only available
     * to secret-key principals; a JWT admin has no single key to describe.
     *
     * @example
     * ```ts
     * // Describes the key you authenticated with, including its live scopes.
     * const key = await client.apiKeys.current()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/api-keys/describe-the-current-api-key | API reference}
     */
    current: (options?: RequestOptions): Promise<ApiKey> =>
      this.request<ApiKey>('GET', '/api_keys/current', options ?? {}),

    /**
     * Creates a publishable or secret API key. For secret keys the response
     * carries `plaintext_token` exactly once — store it client-side immediately
     * because subsequent reads will return `null`.
     *
     * @example
     * ```ts
     * const key = await client.apiKeys.create({
     *   name: 'Backend integration',
     *   key_type: 'secret',
     *   scopes: ['read_orders', 'write_orders'],
     * })
     *
     * // `key.plaintext_token` is available only on this response.
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/api-keys/create-an-api-key | API reference}
     */
    create: (params: ApiKeyCreateParams, options?: RequestOptions): Promise<ApiKey> =>
      this.request<ApiKey>('POST', '/api_keys', { ...options, body: params }),

    /**
     * Updates a key's `name`. `key_type` and `scopes` are fixed at creation —
     * to change authority, create a new key and revoke the old one (`revoke`).
     *
     * @example
     * ```ts
     * // Only `name` is editable — scopes and key_type are fixed at creation.
     * const key = await client.apiKeys.update('key_xxx', { name: 'CI key (renamed)' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/api-keys/update-an-api-key | API reference}
     */
    update: (id: string, params: ApiKeyUpdateParams, options?: RequestOptions): Promise<ApiKey> =>
      this.request<ApiKey>('PATCH', `/api_keys/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.apiKeys.delete('key_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/api-keys/delete-an-api-key | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/api_keys/${id}`, options),

    /**
     * Marks a key revoked without deleting the row (preserves audit history).
     *
     * @example
     * ```ts
     * const key = await client.apiKeys.revoke('key_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/api-keys/revoke-an-api-key | API reference}
     */
    revoke: (id: string, options?: RequestOptions): Promise<ApiKey> =>
      this.request<ApiKey>('PATCH', `/api_keys/${id}/revoke`, options),
  }

  // ============================================
  // Allowed Origins (CORS allowlist for admin cookie auth)
  // ============================================

  /**
   * Origins permitted to call the admin API from a browser. Backs the
   * `Rack::Cors` allowlist and the CSRF boundary of the admin cookie session
   * (see `docs/plans/5.5-admin-auth-cookie-refresh.md`). Each entry is a
   * bare `scheme://host[:port]` — no paths, queries, or fragments.
   */
  readonly allowedOrigins = {
    /**
     * @example
     * ```ts
     * const { data: origins } = await client.allowedOrigins.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/allowed-origins/list-allowed-origins | API reference}
     */
    list: (
      params?: ListParams<AllowedOriginFilters, AllowedOriginSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<AllowedOrigin>> =>
      this.request<PaginatedResponse<AllowedOrigin>>('GET', '/allowed_origins', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const origin = await client.allowedOrigins.get('ao_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/allowed-origins/get-an-allowed-origin | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<AllowedOrigin> =>
      this.request<AllowedOrigin>('GET', `/allowed_origins/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const origin = await client.allowedOrigins.create({
     *   origin: 'https://admin.example.com',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/allowed-origins/create-an-allowed-origin | API reference}
     */
    create: (params: AllowedOriginCreateParams, options?: RequestOptions): Promise<AllowedOrigin> =>
      this.request<AllowedOrigin>('POST', '/allowed_origins', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const origin = await client.allowedOrigins.update('ao_xxx', {
     *   origin: 'https://www.example.com',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/allowed-origins/update-an-allowed-origin | API reference}
     */
    update: (
      id: string,
      params: AllowedOriginUpdateParams,
      options?: RequestOptions,
    ): Promise<AllowedOrigin> =>
      this.request<AllowedOrigin>('PATCH', `/allowed_origins/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.allowedOrigins.delete('ao_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/allowed-origins/delete-an-allowed-origin | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/allowed_origins/${id}`, options),
  }

  // ============================================
  // Webhook Endpoints + Deliveries
  // ============================================

  readonly emailTemplates = {
    /**
     * Every editable email template: customer emails, the layout and shared partials.
     *
     * @example
     * ```ts
     * const templates = await client.emailTemplates.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/list-email-templates | API reference}
     */
    list: (
      params?: EmailTemplateLanguageParams,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<EmailTemplate>> =>
      this.request<PaginatedResponse<EmailTemplate>>('GET', '/email_templates', {
        ...options,
        params,
      }),

    /**
     * One template in one language, with the draft (`expand: ['draft.updated_by']` names who saved it).
     *
     * @example
     * ```ts
     * const template = await client.emailTemplates.get('spree.order_mailer.confirm_email', {
     *   language: 'de',
     *   expand: ['draft.updated_by'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/get-an-email-template | API reference}
     */
    get: (
      id: string,
      params?: EmailTemplateLanguageParams & { expand?: string[] },
      options?: RequestOptions,
    ): Promise<EmailTemplate> =>
      this.request<EmailTemplate>('GET', `/email_templates/${id}`, {
        ...options,
        // getParams keeps only expand and fields, so the language is added back.
        params: {
          ...getParams(params),
          ...(params?.language ? { language: params.language } : {}),
        },
      }),

    /**
     * Goes back to Spree's default and discards the draft. Published versions stay in the history.
     *
     * @example
     * ```ts
     * // Goes back to Spree's default. Published versions stay in the history.
     * const template = await client.emailTemplates.revert('spree.order_mailer.confirm_email')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/revert-an-email-template-to-sprees-default | API reference}
     */
    revert: (
      id: string,
      params?: EmailTemplateVersionParams,
      options?: RequestOptions,
    ): Promise<EmailTemplate> =>
      this.request<EmailTemplate>('DELETE', `/email_templates/${id}`, { ...options, params }),

    draft: {
      /**
       * Saves the draft. A save from a stale `lock_version` is refused with 409.
       *
       * @example
       * ```ts
       * // Pass the lock_version the draft was loaded with: a save made from an
       * // older copy is refused with 409, naming who saved last.
       * const template = await client.emailTemplates.draft.update('spree.order_mailer.confirm_email', {
       *   subject: 'Your order {{ order.number }} is confirmed',
       *   body: '<mj-section><mj-column><mj-text>Thanks, {{ order.customer_name }}!</mj-text></mj-column></mj-section>',
       *   lock_version: 0,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/save-an-email-template-draft | API reference}
       */
      update: (
        id: string,
        params: EmailTemplateDraftParams,
        options?: RequestOptions,
      ): Promise<EmailTemplate> =>
        this.request<EmailTemplate>('PUT', `/email_templates/${id}/draft`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const template = await client.emailTemplates.draft.delete('spree.order_mailer.confirm_email')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/discard-an-email-template-draft | API reference}
       */
      delete: (
        id: string,
        params?: EmailTemplateVersionParams,
        options?: RequestOptions,
      ): Promise<EmailTemplate> =>
        this.request<EmailTemplate>('DELETE', `/email_templates/${id}/draft`, {
          ...options,
          params,
        }),
    },

    /**
     * Makes the draft live; refused with 422 and each problem's email and line when it does not render.
     *
     * @example
     * ```ts
     * // Refused with 422 and each problem's email and line when the draft does not render.
     * const template = await client.emailTemplates.publish('spree.order_mailer.confirm_email')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/publish-an-email-template-draft | API reference}
     */
    publish: (
      id: string,
      params?: EmailTemplateVersionParams,
      options?: RequestOptions,
    ): Promise<EmailTemplate> =>
      this.request<EmailTemplate>('POST', `/email_templates/${id}/publication`, {
        ...options,
        body: params ?? {},
      }),

    /**
     * Renders the template, or unsaved changes to it, with sample data.
     *
     * @example
     * ```ts
     * const preview = await client.emailTemplates.preview('spree.order_mailer.confirm_email', {
     *   body: '<mj-section><mj-column><mj-text>Thanks, {{ order.customer_name }}!</mj-text></mj-column></mj-section>',
     *   record_id: 'or_m3Rp9wXz',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/preview-an-email-template | API reference}
     */
    preview: (
      id: string,
      params?: EmailTemplatePreviewParams,
      options?: RequestOptions,
    ): Promise<EmailTemplatePreview> =>
      this.request<EmailTemplatePreview>('POST', `/email_templates/${id}/preview`, {
        ...options,
        body: params ?? {},
      }),

    /**
     * Sends the rendered template to the signed-in admin.
     *
     * @example
     * ```ts
     * // Sent to the signed-in admin, so this needs a client created with `jwtToken`;
     * // a secret key has no inbox and is refused.
     * const { sent_to } = await client.emailTemplates.sendTest('spree.order_mailer.confirm_email', {
     *   body: '<mj-section><mj-column><mj-text>Thanks, {{ order.customer_name }}!</mj-text></mj-column></mj-section>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/send-a-test-email | API reference}
     */
    sendTest: (
      id: string,
      params?: EmailTemplatePreviewParams,
      options?: RequestOptions,
    ): Promise<{ sent_to: string }> =>
      this.request<{ sent_to: string }>('POST', `/email_templates/${id}/test_email`, {
        ...options,
        body: params ?? {},
      }),

    sampleRecords: {
      /**
       * The store's latest records the template can be previewed with, newest first.
       *
       * @example
       * ```ts
       * // The latest orders to preview the order confirmation with; pass one's id as `record_id`.
       * const { data: records } = await client.emailTemplates.sampleRecords.list(
       *   'spree.order_mailer.confirm_email',
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/list-records-to-preview-an-email-template-with | API reference}
       */
      list: (
        id: string,
        params?: { email_key?: string },
        options?: RequestOptions,
      ): Promise<{ data: EmailTemplateSampleRecord[] }> =>
        this.request<{ data: EmailTemplateSampleRecord[] }>(
          'GET',
          `/email_templates/${id}/sample_records`,
          { ...options, params },
        ),
    },

    revisions: {
      /**
       * Published versions in one language, newest first.
       *
       * @example
       * ```ts
       * const revisions = await client.emailTemplates.revisions.list('spree.order_mailer.confirm_email', {
       *   expand: ['published_by'],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/list-email-template-revisions | API reference}
       */
      list: (
        id: string,
        params?: ListParams & EmailTemplateLanguageParams & Record<string, unknown>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<EmailTemplateRevision>> =>
        this.request<PaginatedResponse<EmailTemplateRevision>>(
          'GET',
          `/email_templates/${id}/revisions`,
          {
            ...options,
            // The language picks the version, so it stays out of the Ransack filters.
            params: params
              ? (({ language, ...list }) => ({
                  ...transformListParams(list),
                  ...(language ? { language } : {}),
                }))(params)
              : undefined,
          },
        ),

      /**
       * Copies a revision into the draft, to publish like any change.
       *
       * @example
       * ```ts
       * // Copies the revision into the draft, to publish like any change.
       * const template = await client.emailTemplates.revisions.restore(
       *   'spree.order_mailer.confirm_email',
       *   'etrv_k5nR8xLq',
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/email-templates/restore-an-email-template-revision | API reference}
       */
      restore: (
        id: string,
        revisionId: string,
        params?: EmailTemplateRestoreParams,
        options?: RequestOptions,
      ): Promise<EmailTemplate> =>
        this.request<EmailTemplate>(
          'POST',
          `/email_templates/${id}/revisions/${revisionId}/restoration`,
          { ...options, body: params ?? {} },
        ),
    },
  }

  /**
   * The events a webhook endpoint can subscribe to, including those installed
   * extensions declare. A `credential` event carries a live credential and
   * needs `credential_permission` to subscribe to; a `deprecated` one names the
   * event that replaces it in `replaced_by`.
   */
  readonly webhookEvents = {
    /**
     * @example
     * ```ts
     * const { data: events } = await client.webhookEvents.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/list-webhook-events | API reference}
     */
    list: (options?: RequestOptions): Promise<PaginatedResponse<WebhookEvent>> =>
      this.request<PaginatedResponse<WebhookEvent>>('GET', '/webhook_events', options),
  }

  /**
   * Outbound webhook subscriptions: each endpoint receives a signed POST when
   * any subscribed event fires (`subscriptions` is a list of event names or
   * `*` patterns). The plaintext `secret_key` is returned **once** on create —
   * persist it client-side immediately because later reads serialize `null`.
   * Each endpoint exposes a nested `deliveries` log for auditing and retry.
   */
  readonly webhookEndpoints = {
    /**
     * @example
     * ```ts
     * const endpoints = await client.webhookEndpoints.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/list-webhook-endpoints | API reference}
     */
    list: (
      params?: ListParams<WebhookEndpointFilters, WebhookEndpointSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<WebhookEndpoint>> =>
      this.request<PaginatedResponse<WebhookEndpoint>>('GET', '/webhook_endpoints', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const endpoint = await client.webhookEndpoints.get('whe_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/get-a-webhook-endpoint | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<WebhookEndpoint> =>
      this.request<WebhookEndpoint>('GET', `/webhook_endpoints/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const endpoint = await client.webhookEndpoints.create({
     *   name: 'Order pipeline',
     *   url: 'https://example.com/webhooks/orders',
     *   active: true,
     *   subscriptions: ['order.placed', 'order.canceled'],
     * })
     *
     * // The plaintext `secret_key` is returned exactly once on create — persist it
     * // immediately so you can verify incoming webhook signatures. Subsequent reads
     * // will return `null`.
     * const signingSecret = endpoint.secret_key
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/create-a-webhook-endpoint | API reference}
     */
    create: (
      params: WebhookEndpointCreateParams,
      options?: RequestOptions,
    ): Promise<WebhookEndpoint> =>
      this.request<WebhookEndpoint>('POST', '/webhook_endpoints', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const endpoint = await client.webhookEndpoints.update('whe_xxx', {
     *   name: 'Order pipeline (v2)',
     *   subscriptions: ['order.placed', 'order.canceled', 'order.paid'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/update-a-webhook-endpoint | API reference}
     */
    update: (
      id: string,
      params: WebhookEndpointUpdateParams,
      options?: RequestOptions,
    ): Promise<WebhookEndpoint> =>
      this.request<WebhookEndpoint>('PATCH', `/webhook_endpoints/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.webhookEndpoints.delete('whe_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/delete-a-webhook-endpoint | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/webhook_endpoints/${id}`, options),

    /**
     * Fires a synthetic `webhook.test` delivery so admins can verify reachability.
     *
     * @example
     * ```ts
     * // Fires a synthetic `webhook.test` delivery so you can verify the endpoint is
     * // reachable and your signature-verification code accepts Spree's payloads.
     * const delivery = await client.webhookEndpoints.sendTest('whe_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/send-a-test-delivery | API reference}
     */
    sendTest: (id: string, options?: RequestOptions): Promise<WebhookDelivery> =>
      this.request<WebhookDelivery>('POST', `/webhook_endpoints/${id}/send_test`, options),

    /**
     * Re-enables an endpoint that was disabled (manually or after auto-disable).
     *
     * @example
     * ```ts
     * // Re-enable an endpoint that was auto-disabled after repeated delivery failures.
     * const endpoint = await client.webhookEndpoints.enable('whe_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/re-enable-a-webhook-endpoint | API reference}
     */
    enable: (id: string, options?: RequestOptions): Promise<WebhookEndpoint> =>
      this.request<WebhookEndpoint>('PATCH', `/webhook_endpoints/${id}/enable`, options),

    /**
     * Manually disable an endpoint with an optional human-readable reason.
     *
     * @example
     * ```ts
     * // Pause an endpoint without deleting it. The optional `reason` is shown next
     * // to the disabled indicator in the admin.
     * const endpoint = await client.webhookEndpoints.disable('whe_xxx', {
     *   reason: 'Investigating elevated 5xx rate',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/disable-a-webhook-endpoint | API reference}
     */
    disable: (
      id: string,
      params?: WebhookEndpointDisableParams,
      options?: RequestOptions,
    ): Promise<WebhookEndpoint> =>
      this.request<WebhookEndpoint>('PATCH', `/webhook_endpoints/${id}/disable`, {
        ...options,
        body: params,
      }),

    deliveries: {
      /**
       * @example
       * ```ts
       * const deliveries = await client.webhookEndpoints.deliveries.list('whe_xxx')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/list-webhook-deliveries | API reference}
       */
      list: (
        endpointId: string,
        params?: ListParams<WebhookDeliveryFilters, WebhookDeliverySort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<WebhookDelivery>> =>
        this.request<PaginatedResponse<WebhookDelivery>>(
          'GET',
          `/webhook_endpoints/${endpointId}/deliveries`,
          { ...options, params: params ? transformListParams(params) : undefined },
        ),

      /**
       * @example
       * ```ts
       * const delivery = await client.webhookEndpoints.deliveries.get('whe_xxx', 'whd_xxx')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/get-a-webhook-delivery | API reference}
       */
      get: (endpointId: string, id: string, options?: RequestOptions): Promise<WebhookDelivery> =>
        this.request<WebhookDelivery>(
          'GET',
          `/webhook_endpoints/${endpointId}/deliveries/${id}`,
          options,
        ),

      /**
       * Creates a new delivery row with the same payload + event_name and
       * queues it. The original row is preserved for audit history.
       *
       * @example
       * ```ts
       * // Creates a new delivery row with the same payload + event_name and queues
       * // it. The original row is preserved for audit history.
       * const delivery = await client.webhookEndpoints.deliveries.redeliver('whe_xxx', 'whd_xxx')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/webhooks/redeliver-a-webhook-delivery | API reference}
       */
      redeliver: (
        endpointId: string,
        id: string,
        options?: RequestOptions,
      ): Promise<WebhookDelivery> =>
        this.request<WebhookDelivery>(
          'POST',
          `/webhook_endpoints/${endpointId}/deliveries/${id}/redeliver`,
          options,
        ),
    },
  }

  // ============================================
  // Roles (staff roles + catalog permissions)
  // ============================================

  readonly roles = {
    /**
     * @example
     * ```ts
     * const { data: roles } = await client.roles.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/list-roles | API reference}
     */
    list: (
      params?: ListParams<RoleFilters, RoleSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Role>> =>
      this.request<PaginatedResponse<Role>>('GET', '/roles', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Role> =>
      this.request<Role>('GET', `/roles/${id}`, {
        ...options,
        params: getParams(params),
      }),

    /**
     * @example
     * ```ts
     * const role = await client.roles.create({
     *   name: 'order_manager',
     *   description: 'Handles daily orders',
     *   permissions: ['write_orders', 'read_customers'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/create-a-role | API reference}
     */
    create: (params: RoleCreateParams, options?: RequestOptions): Promise<Role> =>
      this.request<Role>('POST', '/roles', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const role = await client.roles.update('role_abc123', {
     *   permissions: ['write_orders', 'write_payments', 'read_customers'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/update-a-role | API reference}
     */
    update: (id: string, params: RoleUpdateParams, options?: RequestOptions): Promise<Role> =>
      this.request<Role>('PATCH', `/roles/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.roles.delete('role_abc123')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/delete-a-role | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/roles/${id}`, options),
  }

  // ============================================
  // Seller roles (the roles sellers' teams use)
  // ============================================

  readonly sellerRoles = {
    /**
     * @example
     * ```ts
     * const { data: sellerRoles } = await client.sellerRoles.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-seller-roles | API reference}
     */
    list: (options?: RequestOptions): Promise<PaginatedResponse<SellerRole>> =>
      this.request<PaginatedResponse<SellerRole>>('GET', '/seller_roles', options),

    get: (id: string, options?: RequestOptions): Promise<SellerRole> =>
      this.request<SellerRole>('GET', `/seller_roles/${id}`, options),

    /**
     * @example
     * ```ts
     * // Every seller gets the role at once, ready to give to a teammate.
     * const sellerRole = await client.sellerRoles.create({
     *   name: 'Catalog',
     *   description: 'Lists products and keeps stock up to date.',
     *   permissions: ['write_products', 'write_media', 'write_stock'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/create-a-seller-role | API reference}
     */
    create: (params: SellerRoleCreateParams, options?: RequestOptions): Promise<SellerRole> =>
      this.request<SellerRole>('POST', '/seller_roles', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const sellerRole = await client.sellerRoles.update('srole_UkLWZg9DAJ', {
     *   permissions: ['write_products', 'write_media'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/update-a-seller-role | API reference}
     */
    update: (
      id: string,
      params: SellerRoleUpdateParams,
      options?: RequestOptions,
    ): Promise<SellerRole> =>
      this.request<SellerRole>('PATCH', `/seller_roles/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.sellerRoles.delete('srole_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/delete-a-seller-role | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/seller_roles/${id}`, options),

    /**
     * Links every seller not linked to this role yet.
     *
     * @example
     * ```ts
     * // Gives owners who were narrowed by hand back what was taken away.
     * const sellerRole = await client.sellerRoles.linkSellers('srole_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/link-sellers-to-a-seller-role | API reference}
     */
    linkSellers: (id: string, options?: RequestOptions): Promise<SellerRole> =>
      this.request<SellerRole>('POST', `/seller_roles/${id}/link_sellers`, options),

    /** Sellers not linked to this role, and what linking would give each. */
    unlinkedSellers: {
      /**
       * @example
       * ```ts
       * const { data: unlinkedSellers } = await client.sellerRoles.unlinkedSellers.list('srole_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/sellers/list-sellers-not-linked-to-a-seller-role | API reference}
       */
      list: (id: string, options?: RequestOptions): Promise<{ data: SellerRoleUnlinkedSeller[] }> =>
        this.request<{ data: SellerRoleUnlinkedSeller[] }>(
          'GET',
          `/seller_roles/${id}/unlinked_sellers`,
          options,
        ),
    },
  }

  // ============================================
  // Permissions (the grant vocabulary — read-only catalog)
  // ============================================

  readonly permissions = {
    /**
     * @example
     * ```ts
     * const { data: permissions } = await client.permissions.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/admin-api/staff/list-the-permission-catalog | API reference}
     */
    list: ((
      params?: PermissionListParams | RequestOptions,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Permission>> => {
      // Before 6.2 the request options were the only argument.
      if (params && !('audience' in params) && options === undefined) {
        return this.request<PaginatedResponse<Permission>>(
          'GET',
          '/permissions',
          params as RequestOptions,
        )
      }
      return this.request<PaginatedResponse<Permission>>('GET', '/permissions', {
        ...options,
        params: params as PermissionListParams,
      })
    }) as {
      (
        params?: PermissionListParams,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Permission>>
      /** @deprecated Pass the request options second: `list({}, options)`. Removed in 6.7. */
      (options: RequestOptions): Promise<PaginatedResponse<Permission>>
    },
  }
}

// Re-export for type convenience
export type {
  EmailPasswordLogin,
  ListParams,
  LoginCredentials,
  PaginatedResponse,
  ProviderLogin,
  RequestOptions,
}
