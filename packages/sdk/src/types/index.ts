import type { ListParams, PaginationMeta } from '@spree/sdk-core'
import type {
  CategoryFilters,
  CategorySort,
  CollectionFilters,
  CollectionSort,
  OrderFilters,
  OrderSort,
  ProductFilters,
  ProductSort,
} from './filters.generated'
import type {
  AppliedPromotion,
  Cart as CartType,
  Company,
  CompanyMembership,
  Product,
  ProductFilterAvailability,
  ProductFilterAvailabilityOption,
  ProductFilterCategory,
  ProductFilterCategoryOption,
  ProductFilterOption,
  ProductFilterOptionValue,
  ProductFilterPriceRange,
  ProductFilterSortOption,
  ProductFilters as ProductFiltersResult,
} from './generated'
import type { AddressUpdateParams, CompanyAddressUpdateParams, LineItemInputParams } from './params'

export * from './filters.generated'
// Re-export all generated types (unprefixed: Product, Order, etc.)
export type {
  Address,
  AddressOwner,
  AppliedPromotion,
  Base,
  Cart,
  Category,
  Channel,
  Claim,
  ClaimLineItem,
  Collection,
  Company,
  CompanyInvitation,
  CompanyMembership,
  CompanyRole,
  Country,
  CreditCard,
  Currency,
  Customer,
  CustomerGroup,
  CustomField,
  CustomFieldChoice,
  CustomFieldDefinition,
  CustomFieldValidations,
  DataRequest,
  Delivery,
  DeliveryMethod,
  DeliveryRate,
  DigitalAsset,
  DigitalLink,
  Fee,
  FileUpload,
  FreightSummary,
  Fulfillment,
  GiftCard,
  GiftCardBatch,
  GiftCardRecipient,
  Invitation,
  Invoice,
  InvoiceRequest,
  LineItem,
  Locale,
  Market,
  Media,
  NewsletterSubscriber,
  OauthConsentRequest,
  OauthGrant,
  OauthRedirect,
  OptionType,
  OptionValue,
  Order,
  OrderDocument,
  OrderGroup,
  Payment,
  PaymentMethod,
  PaymentSession,
  PaymentSetupSession,
  PaymentSource,
  Policy,
  Price,
  PriceBreak,
  Product,
  Promotion,
  Refund,
  Return,
  ReturnLineItem,
  Seller,
  State,
  StockLocation,
  Store,
  StoreCredit,
  TaxExemptionCertificate,
  TaxExemptionReason,
  TaxIdentifier,
  TaxIdentifierKind,
  TaxLine,
  Variant,
  Wishlist,
  WishlistItem,
} from './generated'
export type * from './params'

// Convenience aliases for the inline types of the generated Cart
/**
 * A single unsatisfied checkout prerequisite: the checkout `step` it belongs
 * to (e.g. "address", "payment"), the `field` that needs to be satisfied
 * (e.g. "email", "shipping_address"), a machine-readable `code` and a
 * human-readable `message`.
 */
export type CheckoutRequirement = CartType['requirements'][number]
export type CartWarning = CartType['warnings'][number]

// Hand-written domain types
export type {
  ErrorResponse,
  ListParams,
  ListResponse,
  LocaleDefaults,
  PaginatedResponse,
  PaginationMeta,
} from '@spree/sdk-core'

// Store auth types
export interface AuthTokens {
  token: string
  refresh_token: string
  user: {
    id: string
    email: string
    first_name: string | null
    last_name: string | null
  }
}

/**
 * A customer who has just registered. They are signed in, unless the store
 * requires a confirmed email address: then both tokens are `null`, and Spree
 * emailed them a link. Check `token` before starting a session. `company` is
 * there when one was registered with the account.
 */
export type CustomerRegistration = (
  | AuthTokens
  | (Omit<AuthTokens, 'token' | 'refresh_token'> & { token: null; refresh_token: null })
) & { company?: Company }

/**
 * The membership an accepted company invitation became. A person who registered
 * by accepting is signed in, so `token`, `refresh_token` and `user` are there
 * too; a customer who was already signed in keeps the session they have.
 */
export type AcceptedCompanyInvitation = CompanyMembership & Partial<AuthTokens>

export type { EmailPasswordLogin, LoginCredentials, ProviderLogin } from '@spree/sdk-core'

export type ProductListParams = ListParams<ProductFilters, ProductSort>

export type ProductLookupParams = {
  /**
   * Up to 100 products at once, each by product ID, variant ID or slug, as
   * `products.get` takes them. Products come back in the order asked, each
   * once; an ID that matches nothing is left out. Search, filters, sort and
   * paging do not apply.
   */
  ids?: string[]
}

/** A product list's meta. A lookup by `ids` says which product each ID found. */
export interface ProductListMeta extends PaginationMeta {
  /** Each ID that matched, mapped to its product's ID. Only on a lookup by `ids`. */
  ids?: Record<string, string>
}

export interface ProductListResponse {
  data: Product[]
  meta: ProductListMeta
}

export type CategoryListParams = ListParams<CategoryFilters, CategorySort>

export type CollectionListParams = ListParams<CollectionFilters, CollectionSort>

export type OrderListParams = ListParams<OrderFilters, OrderSort>

/** @deprecated Renamed to `LineItemInputParams`. Removed in 6.5. */
export type LineItemInput = LineItemInputParams

/** @deprecated Split by action: `AddressCreateParams` and `AddressUpdateParams`. Removed in 6.5. */
export type AddressParams = AddressUpdateParams

/** @deprecated Split by action: `CompanyAddressCreateParams` and `CompanyAddressUpdateParams`. Removed in 6.5. */
export type CompanyAddressParams = CompanyAddressUpdateParams

/** @deprecated Renamed to `AppliedPromotion`, the type of `cart.discounts` and `order.discounts`. Removed in 6.5. */
export type Discount = AppliedPromotion

// Product filters: the names storefronts import, kept as aliases of the generated types
export type FilterOption = ProductFilterAvailabilityOption
export type OptionFilterOption = ProductFilterOptionValue
export type CategoryFilterOption = ProductFilterCategoryOption
export type PriceRangeFilter = ProductFilterPriceRange
export type AvailabilityFilter = ProductFilterAvailability
export type OptionFilter = ProductFilterOption
export type CategoryFilter = ProductFilterCategory
export type ProductFilter = PriceRangeFilter | AvailabilityFilter | OptionFilter | CategoryFilter
export type SortOption = ProductFilterSortOption
export type ProductFiltersResponse = ProductFiltersResult

export interface ProductFiltersParams {
  category_id?: string
  collection_id?: string
  /** The listing's active filters, so the counts describe the products it shows. */
  q?: ProductFilters & Record<string, unknown>
}

// The building blocks of the generated filter types, for a declaration file
// that extends them (see `spree filters types`).
export type {
  BooleanFilters,
  CodeFilters,
  CustomFieldValueFilters,
  EnumFilters,
  IdFilters,
  OrFilters,
  Prefixed,
  RangeFilters,
  SortKey,
  TextFilters,
} from '@spree/sdk-core'
// Named enums — open string unions for lists an extension may extend (statuses, fee kinds)
export type * from './generated/Enums'
