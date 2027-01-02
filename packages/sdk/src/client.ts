import type {
  CodeInput,
  CountryCode,
  CurrencyCode,
  LocaleCode,
  LocaleDefaults,
  RequestConfig,
  RetryConfig,
} from '@spree/sdk-core'
import { createRequestFn, type Extended, extendClient, resolveRetryConfig } from '@spree/sdk-core'
import type { StoreExtension } from './extensions'
import { withBuyerIp } from './request-options'
import { StoreClient } from './store-client'

export interface ClientConfig {
  /** Base URL of the Spree API (e.g., 'https://api.mystore.com') */
  baseUrl: string
  /** Publishable API key for Store API access */
  publishableKey: string
  /** Custom fetch implementation (optional, defaults to global fetch) */
  fetch?: typeof fetch
  /** Retry configuration. Enabled by default. Pass false to disable. */
  retry?: RetryConfig | false
  /** Default locale for API requests (e.g., 'fr') */
  locale?: CodeInput<LocaleCode>
  /** Default currency for API requests (e.g., 'EUR') */
  currency?: CodeInput<CurrencyCode>
  /** Default country ISO code for market resolution (e.g., 'FR') */
  country?: CodeInput<CountryCode>
  /** Default channel code (e.g., 'pos', 'wholesale') sent as X-Spree-Channel */
  channel?: string
  /**
   * Default company the customer buys for, by id, sent as X-Spree-Company. Only for a client that serves one
   * customer: on a server that shares a client between shoppers, pass `company` with each request.
   */
  company?: string
}

export interface Client extends StoreClient {
  /** Whether this client retries failed requests: false only when it was created with `retry: false`. */
  readonly retryEnabled: boolean
  /** Set default locale for all subsequent requests */
  setLocale(locale: LocaleCode): void
  /** @deprecated Pass a `LocaleCode` from `@spree/core`. A plain string stops being accepted in 6.6. */
  setLocale(locale: string): void
  /** Set default currency for all subsequent requests */
  setCurrency(currency: CurrencyCode): void
  /** @deprecated Pass a `CurrencyCode` from `@spree/core`. A plain string stops being accepted in 6.6. */
  setCurrency(currency: string): void
  /** Set default country for all subsequent requests */
  setCountry(country: CountryCode): void
  /** @deprecated Pass a `CountryCode` from `@spree/core`. A plain string stops being accepted in 6.6. */
  setCountry(country: string): void
  /** Set default sales-channel code for all subsequent requests */
  setChannel(channel: string): void
  /** Set the company the customer buys for on all subsequent requests, or `undefined` to name none */
  setCompany(company: string | undefined): void
  /**
   * Returns a client with a package's namespace added, built on this one
   * (see `defineStoreExtension`). This client is left as it was; both share
   * its settings, so a token or locale set on either applies to the other.
   *
   * @example
   * ```ts
   * const client = base.extend(quotes)
   * await client.quotes.get('quote_1')
   * ```
   */
  extend<Name extends string, Namespace>(
    extension: StoreExtension<Name, Namespace>,
  ): Extended<this, Name, Namespace>
}

/**
 * Create a new Spree Store SDK client.
 *
 * Returns a flat client with all store resources directly accessible:
 * ```ts
 * const client = createClient({ baseUrl: '...', publishableKey: '...' })
 * client.products.list()
 * client.carts.create()
 * client.orders.get('order_1')
 * ```
 */
export function createClient(config: ClientConfig): Client {
  const baseUrl = config.baseUrl.replace(/\/$/, '')
  const fetchFn = config.fetch || fetch.bind(globalThis)

  const defaults: LocaleDefaults = {
    locale: config.locale,
    currency: config.currency,
    country: config.country,
    channel: config.channel,
    company: config.company,
  }

  const retryConfig = resolveRetryConfig(config.retry)

  const requestConfig: RequestConfig = { baseUrl, fetchFn, retryConfig }

  const requestFn = withBuyerIp(
    createRequestFn(
      requestConfig,
      '/api/v3/store',
      { headerName: 'x-spree-api-key', headerValue: config.publishableKey },
      defaults,
    ),
  )

  const storeClient = new StoreClient(requestFn)

  // Build the flat client by spreading StoreClient's prototype methods/properties
  // and adding locale/currency/country setters
  const client = Object.create(storeClient, {
    retryEnabled: { value: retryConfig !== false, enumerable: true },
  }) as Client

  client.setLocale = (locale: string) => {
    defaults.locale = locale
  }
  client.setCurrency = (currency: string) => {
    defaults.currency = currency
  }
  client.setCountry = (country: string) => {
    defaults.country = country
  }
  client.setChannel = (channel: string) => {
    defaults.channel = channel
  }
  client.setCompany = (company: string | undefined) => {
    defaults.company = company
  }

  client.extend = function <Name extends string, Namespace>(
    this: Client,
    extension: StoreExtension<Name, Namespace>,
  ) {
    return extendClient(this, 'store', requestFn, extension)
  } as Client['extend']

  return client
}
