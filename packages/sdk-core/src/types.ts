import type { CodeInput, CountryCode, CurrencyCode, LocaleCode } from '@spree/core'

// Locale defaults for client-level configuration
export interface LocaleDefaults {
  locale?: CodeInput<LocaleCode>
  currency?: CodeInput<CurrencyCode>
  country?: CodeInput<CountryCode>
  /** Channel code (e.g., 'pos', 'wholesale') sent as X-Spree-Channel */
  channel?: string
  /** Id of the company the customer buys for, sent as X-Spree-Company */
  company?: string
}

// API Response types
export interface PaginationMeta {
  page: number
  limit: number
  count: number
  pages: number
  from: number
  to: number
  in: number
  previous: number | null
  next: number | null
}

export interface ListResponse<T> {
  data: T[]
}

export interface PaginatedResponse<T> extends ListResponse<T> {
  meta: PaginationMeta
}

/**
 * One validation failure. The Admin API reports the Rails error `code`
 * alongside the resolved `message` and whatever values the validation
 * interpolates (`count`, `value`, …), so a client can render its own copy
 * and fall back to `message` when it has no translation for the code. `code`
 * is null for a message added as a bare string, which has no code to render.
 */
export interface ValidationErrorDetail {
  code: string | null
  message: string
  /**
   * True when the model gave this code its own wording rather than using the
   * code's default — a webhook URL reports `invalid` but answers "must be a
   * valid http or https URL". A client holding its own translation of `code`
   * should render `message` instead when this is set, or it loses what the
   * override was for. The server decides it, since the comparison is against
   * the code's default in the locale the message was resolved in.
   */
  specific?: boolean
  [interpolation: string]: unknown
}

export interface ErrorResponse {
  error: {
    code: string
    message: string
    /**
     * Per-attribute failures. The Store API reports plain message strings;
     * the Admin API reports {@link ValidationErrorDetail} objects.
     */
    details?: Record<string, string[] | ValidationErrorDetail[]>
  }
}

// Query params
interface PageParams {
  page?: number
  limit?: number
  /** Associations to expand. Supports dot notation for nested expand (max 4 levels), e.g. ['variants', 'variants.media'] */
  expand?: string[]
  /** Fields to include in response, e.g. ['name', 'slug', 'price']. Omit to return all fields. 'id' is always included. */
  fields?: string[]
  /** @deprecated Not a param in Spree 6. Use `limit`. */
  per_page?: never
  /** @deprecated Not a param in Spree 6. Use `expand`, an array: `expand: ['variants', 'media']`. */
  include?: never
  /** @deprecated Not a param in Spree 6. Use `expand`, an array: `expand: ['variants', 'media']`. */
  includes?: never
}

/**
 * A list request: pagination, expansion, sorting and the endpoint's filters
 * (`F`, generated from the API's filter tables, sent as `q[...]`).
 */
export type ListParams<
  F extends object = Record<never, never>,
  S extends string = string,
> = PageParams & {
  /** Sort order. Prefix with - for descending, e.g. '-created_at', 'name'. Comma-separated for multiple fields. */
  sort?: S
  /**
   * Filters the typed params do not list, such as ones your app adds, sent as
   * given and not checked: `{ q: { erp_id_eq: 'ERP-1' } }`.
   */
  q?: Record<string, unknown>
} & F

// Address params
export interface AddressParams {
  first_name: string
  last_name: string
  address1: string
  address2?: string
  city: string
  postal_code: string
  phone?: string
  company?: string
  /** ISO 3166-1 alpha-2 country code (e.g., "US", "DE") */
  country_code: CountryCode
  /** ISO 3166-2 subdivision code without country prefix (e.g., "CA", "NY") */
  state_abbr?: string
  /** State name - used for countries without predefined states */
  state_name?: string
  /** When true, relaxes validation requirements (name, phone, postal_code, street) */
  quick_checkout?: boolean
  /** Set as default billing address */
  is_default_billing?: boolean
  /** Set as default shipping address */
  is_default_shipping?: boolean
}

// Authentication

/**
 * Built-in email/password login. The default when `provider` is omitted.
 */
export interface EmailPasswordLogin {
  provider?: 'email'
  email: string
  password: string
}

/**
 * Provider-dispatched login. The `provider` field selects a strategy registered
 * server-side in `Spree.store_authentication_strategies` (or `admin_authentication_strategies`).
 * Additional fields are forwarded to the strategy's `authenticate` method — consult its
 * documentation for the required shape (e.g. `{ provider: 'auth0', token: '<jwt>' }`).
 */
export interface ProviderLogin {
  provider: string
  [key: string]: unknown
}

export type LoginCredentials = EmailPasswordLogin | ProviderLogin

/**
 * One setting in a {@link PreferenceSchema}: a JSON Schema (draft 2020-12)
 * property. `format` names the domain (`money`, `currency`, `iso-country`,
 * `prefixed-id`, `date`, …); a type that includes `'null'` may be unset.
 */
export interface PreferencePropertySchema {
  type?: string | string[]
  format?: string
  pattern?: string
  enum?: Array<string | number | boolean | null>
  default?: unknown
  items?: PreferencePropertySchema
  properties?: Record<string, PreferencePropertySchema>
  required?: string[]
  additionalProperties?: boolean | PreferencePropertySchema
  propertyNames?: PreferencePropertySchema
  /** A secret: read back masked (`••••1234`). Sending the mask back keeps it; `null` clears it. */
  'x-spree-secret'?: boolean
  /** The prefix every id in an id list carries (`ch` for `ch_…`). */
  'x-spree-prefix'?: string
  /** A longer text, best edited in a multi-line field. */
  'x-spree-widget'?: 'textarea'
  /** Display labels for `enum` values that cannot name themselves, keyed by value. */
  'x-spree-choice-labels'?: Record<string, string>
}

/**
 * The JSON Schema of a type's `preferences`, as every `/…/types` endpoint
 * returns it. A key it does not list is refused on write.
 */
export interface PreferenceSchema {
  type: 'object'
  properties: Record<string, PreferencePropertySchema>
  additionalProperties: false
}

/**
 * One authentication provider the store accepts.
 *
 * `password` providers are driven by the login form; `redirect` providers send
 * the browser to `authorization_url` and come back through the OAuth callback.
 */
export interface AuthProvider {
  /** Registry key, e.g. "email" or "entra". Identifies the provider on login. */
  key: string
  kind: 'password' | 'redirect'
  /** Button label for redirect providers. Absent for password providers. */
  label?: string
  /** Where to send the browser. Absent if the provider is misconfigured or unreachable. */
  authorization_url?: string
}

export interface AuthProvidersResponse {
  providers: AuthProvider[]
}
