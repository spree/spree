import {
  type CodeInput,
  type CountryCode,
  type CurrencyCode,
  type LocaleCode,
  randomUUID,
} from '@spree/core'
import { warnOnRemovedRequestOptions } from './removed-names'
import type { ErrorResponse, LocaleDefaults, ValidationErrorDetail } from './types'

export interface RetryConfig {
  /** Maximum number of retries (default: 2) */
  maxRetries?: number
  /** HTTP status codes to retry on (default: [429, 500, 502, 503, 504]) */
  retryOnStatus?: number[]
  /** Base delay in ms for exponential backoff (default: 300) */
  baseDelay?: number
  /** Maximum delay in ms (default: 10000) */
  maxDelay?: number
  /** Whether to retry on network errors (default: true) */
  retryOnNetworkError?: boolean
}

export interface RequestOptions {
  /** Bearer token for authenticated requests */
  token?: string
  /** Spree token for guest cart/checkout/order access */
  spreeToken?: string
  /** Locale for translated content (e.g., 'en', 'fr') */
  locale?: CodeInput<LocaleCode>
  /** Currency for prices (e.g., 'USD', 'EUR') */
  currency?: CodeInput<CurrencyCode>
  /** Country ISO code for market resolution (e.g., 'US', 'DE') */
  country?: CodeInput<CountryCode>
  /** Channel code (e.g., 'pos', 'wholesale') sent as X-Spree-Channel — selects which sales channel scopes the request */
  channel?: string
  /**
   * Id of the company a signed-in customer buys for (e.g., 'comp_86Rf07xd4z'), sent as X-Spree-Company.
   * Products, prices, price breaks and quantity rules then follow that company. A cart keeps its own. Store API only.
   */
  company?: string
  /** Idempotency key for safe retries of mutating requests (max 255 characters) */
  idempotencyKey?: string
  /** Custom headers */
  headers?: Record<string, string>
  /** Aborts the request, for example `AbortSignal.timeout(5000)` to give up after five seconds. */
  signal?: AbortSignal
  /** @deprecated Not an option in Spree 6. The guest cart token is `spreeToken`. */
  orderToken?: never
  /** @deprecated Not an option in Spree 6. The customer or admin JWT is `token`. */
  bearerToken?: never
}

export interface InternalRequestOptions extends RequestOptions {
  body?: unknown
  params?: Record<string, string | number | boolean | (string | number)[] | undefined>
}

export class SpreeError extends Error {
  public readonly code: string
  public readonly status: number
  public readonly details?: Record<string, string[] | ValidationErrorDetail[]>
  /** The response's headers, such as `Retry-After` on a `429`. */
  public readonly headers?: Headers

  constructor(response: ErrorResponse, status: number, headers?: Headers) {
    super(response.error.message)
    this.name = 'SpreeError'
    this.code = response.error.code
    this.status = status
    this.details = response.error.details
    this.headers = headers
  }
}

export type RequestFn = <T>(
  method: string,
  path: string,
  options?: InternalRequestOptions,
) => Promise<T>

/** Sets a header in place of one the caller sent in another case, which fetch would join to it. */
function setHeader(headers: Record<string, string>, name: string, value: string): void {
  for (const key of Object.keys(headers)) {
    if (key.toLowerCase() === name) delete headers[key]
  }
  headers[name] = value
}

function calculateDelay(attempt: number, config: Required<RetryConfig>): number {
  const exponentialDelay = config.baseDelay * 2 ** attempt
  const jitter = Math.random() * config.baseDelay
  return Math.min(exponentialDelay + jitter, config.maxDelay)
}

// Retry-After is either a number of seconds or an HTTP date (RFC 9110).
// Answers undefined when the value is neither, so the caller backs off instead.
function retryAfterDelay(retryAfter: string | null): number | undefined {
  if (!retryAfter) return undefined

  const seconds = Number(retryAfter)
  const delay = Number.isNaN(seconds) ? Date.parse(retryAfter) - Date.now() : seconds * 1000
  return Number.isNaN(delay) ? undefined : Math.max(delay, 0)
}

/** Waits `ms`, or rejects with the signal's reason as soon as it aborts. */
function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) {
      reject(signal.reason)
      return
    }
    const onAbort = () => {
      clearTimeout(timer)
      reject(signal?.reason)
    }
    const timer = setTimeout(() => {
      signal?.removeEventListener('abort', onAbort)
      resolve()
    }, ms)
    signal?.addEventListener('abort', onAbort, { once: true })
  })
}

/**
 * The idempotency key a request goes out with: the caller's own, or a new one
 * for a write that may be retried. A client that sends a request again itself,
 * such as after renewing the token, asks for the key once and passes it to
 * every attempt.
 */
export function resolveIdempotencyKey(
  method: string,
  idempotencyKey: string | undefined,
  retryConfig: RequestConfig['retryConfig'],
): string | undefined {
  const isMutating = method !== 'GET' && method !== 'HEAD'
  return (
    idempotencyKey ?? (isMutating && retryConfig ? `spree-sdk-retry-${randomUUID()}` : undefined)
  )
}

function shouldRetryOnStatus(
  method: string,
  response: Response,
  config: Required<RetryConfig>,
  hasIdempotencyKey: boolean,
): boolean {
  const { status } = response
  // An earlier attempt with this idempotency key is still running on the
  // server (idempotency_key_in_progress). It is the only 409 that carries
  // Retry-After; retrying with the same key reads back that attempt's answer.
  if (hasIdempotencyKey && status === 409 && response.headers.has('Retry-After')) {
    return true
  }

  const isIdempotent = method === 'GET' || method === 'HEAD' || hasIdempotencyKey
  if (isIdempotent) {
    return config.retryOnStatus.includes(status)
  }
  return status === 429
}

function shouldRetryOnNetworkError(
  method: string,
  config: Required<RetryConfig>,
  hasIdempotencyKey: boolean,
): boolean {
  if (!config.retryOnNetworkError) return false
  return method === 'GET' || method === 'HEAD' || hasIdempotencyKey
}

export interface RequestConfig {
  baseUrl: string
  fetchFn: typeof fetch
  retryConfig: Required<RetryConfig> | false
  /**
   * Credentials mode for cross-origin requests. Pass `'include'` for cookie-based auth.
   * Defaults to fetch's built-in default (`'same-origin'` in browsers) when omitted.
   */
  credentials?: RequestCredentials
  /**
   * Called once per HTTP attempt, after it succeeds or fails. Bodies and
   * headers are passed by reference, credentials included, so a listener that
   * stores them must copy and redact first.
   */
  onRequestComplete?: (event: RequestCompleteEvent) => void
}

/** One finished HTTP attempt, as `onRequestComplete` receives it. */
export interface RequestCompleteEvent {
  method: string
  /** Path including the API prefix, e.g. `/api/v3/admin/products`. */
  path: string
  query?: InternalRequestOptions['params']
  /** The full URL requested, with the base and the serialised query. */
  url: string
  /** `null` when no response arrived (network error). */
  status: number | null
  durationMs: number
  /** The `X-Request-Id` response header, for matching server logs. */
  requestId: string | null
  requestHeaders: Record<string, string>
  requestBody: unknown
  /** Parsed JSON, or `undefined` when the body was empty or not read. */
  responseBody: unknown
  error?: unknown
}

export interface AuthConfig {
  headerName: string
  headerValue: string
}

/**
 * Creates a bound request function for a specific API scope (store or admin).
 */
export function createRequestFn(
  config: RequestConfig,
  basePath: string,
  auth: AuthConfig,
  defaults?: LocaleDefaults,
): RequestFn {
  return async function request<T>(
    method: string,
    path: string,
    options: InternalRequestOptions = {},
  ): Promise<T> {
    const { token, spreeToken, idempotencyKey, headers = {}, body, params, signal } = options
    warnOnRemovedRequestOptions(options)

    // Per-request options override client-level defaults
    const locale = options.locale ?? defaults?.locale
    const currency = options.currency ?? defaults?.currency
    const country = options.country ?? defaults?.country
    const channel = options.channel ?? defaults?.channel
    const company = options.company ?? defaults?.company

    // Build URL with query params.
    // `new URL(path)` throws on a relative path. When baseUrl is empty (browser
    // hitting a same-origin proxy like Vite dev), resolve against window.location.
    const urlBase =
      config.baseUrl || (typeof window !== 'undefined' ? window.location?.origin : undefined)
    if (!urlBase) {
      throw new TypeError(
        'sdk-core: baseUrl is required in non-browser environments (no window.location to resolve relative URLs against)',
      )
    }
    const url = new URL(`${config.baseUrl}${basePath}${path}`, urlBase)
    if (params) {
      Object.entries(params).forEach(([key, value]) => {
        if (value !== undefined) {
          if (Array.isArray(value)) {
            for (const v of value) {
              url.searchParams.append(key, String(v))
            }
          } else {
            url.searchParams.set(key, String(value))
          }
        }
      })
    }
    // A multipart body sets its own Content-Type, boundary included.
    const isFormData = typeof FormData !== 'undefined' && body instanceof FormData

    // Build headers
    const requestHeaders: Record<string, string> = {
      ...(isFormData ? {} : { 'Content-Type': 'application/json' }),
      ...headers,
    }

    if (auth.headerName && auth.headerValue) {
      requestHeaders[auth.headerName] = auth.headerValue
    }

    if (token) {
      requestHeaders.Authorization = `Bearer ${token}`
    }

    if (spreeToken) {
      setHeader(requestHeaders, 'x-spree-token', spreeToken)
    }

    if (locale) {
      setHeader(requestHeaders, 'x-spree-locale', locale)
    }

    if (currency) {
      setHeader(requestHeaders, 'x-spree-currency', currency)
    }

    if (country) {
      setHeader(requestHeaders, 'x-spree-country', country)
    }

    if (channel) {
      setHeader(requestHeaders, 'x-spree-channel', channel)
    }

    if (company) {
      setHeader(requestHeaders, 'x-spree-company', company)
    }

    // Auto-generate idempotency key for mutating requests when retries are enabled (Stripe-style).
    // User-supplied keys take precedence over auto-generated ones.
    const effectiveIdempotencyKey = resolveIdempotencyKey(
      method,
      idempotencyKey,
      config.retryConfig,
    )

    if (effectiveIdempotencyKey) {
      requestHeaders['Idempotency-Key'] = effectiveIdempotencyKey
    }

    const hasIdempotencyKey = !!effectiveIdempotencyKey
    const maxAttempts = config.retryConfig ? config.retryConfig.maxRetries + 1 : 1

    const onComplete = config.onRequestComplete
    let startedAt = 0
    const report = (response: Response | null, responseBody: unknown, error?: unknown) => {
      if (!onComplete) return
      try {
        onComplete({
          method,
          path: `${basePath}${path}`,
          query: params,
          url: url.toString(),
          status: response?.status ?? null,
          durationMs: performance.now() - startedAt,
          requestId: response?.headers.get('x-request-id') ?? null,
          requestHeaders,
          requestBody: body,
          responseBody,
          ...(error === undefined ? {} : { error }),
        })
      } catch {
        // A broken listener must never fail the request it observes.
      }
    }
    // Not awaited, so a body that fails to parse still rejects past the retry loop.
    const reportBody = <R>(response: Response, parsed: Promise<R>): Promise<R> => {
      if (!onComplete) return parsed
      return parsed.then(
        (data) => {
          report(response, data)
          return data
        },
        (error) => {
          report(response, undefined, error)
          throw error
        },
      )
    }

    for (let attempt = 0; attempt < maxAttempts; attempt++) {
      if (onComplete) startedAt = performance.now()
      // Whether this attempt's response was already reported, so an abort after it is not reported again.
      let reported = false
      try {
        const response = await config.fetchFn(url.toString(), {
          method,
          headers: requestHeaders,
          body: isFormData ? body : body ? JSON.stringify(body) : undefined,
          credentials: config.credentials,
          signal,
        })

        if (!response.ok) {
          const isLastAttempt = attempt >= maxAttempts - 1

          if (
            !isLastAttempt &&
            config.retryConfig &&
            shouldRetryOnStatus(method, response, config.retryConfig, hasIdempotencyKey)
          ) {
            report(response, undefined)
            reported = true
            const retryAfter = retryAfterDelay(response.headers.get('Retry-After'))
            const delay =
              retryAfter === undefined
                ? calculateDelay(attempt, config.retryConfig)
                : Math.min(retryAfter, config.retryConfig.maxDelay)
            await sleep(delay, signal)
            continue
          }

          // An abort while the body arrives is the caller's, not a malformed body.
          const errorBody: ErrorResponse | null = await response.json().catch((error) => {
            if (!signal?.aborted) return null
            report(response, undefined, error)
            reported = true
            throw error
          })
          // Proxy error pages and empty bodies must not turn HTTP failures into network retries.
          const spreeError =
            typeof errorBody?.error?.code === 'string' &&
            typeof errorBody.error.message === 'string'
              ? new SpreeError(errorBody, response.status, response.headers)
              : new SpreeError(
                  {
                    error: {
                      code: 'http_error',
                      message: `Request failed with status ${response.status}`,
                    },
                  },
                  response.status,
                  response.headers,
                )
          report(response, errorBody ?? undefined, spreeError)
          throw spreeError
        }

        // Handle 204 No Content (empty body)
        if (response.status === 204) {
          report(response, undefined)
          return undefined as T
        }

        // Handle 202 Accepted — may or may not have a body
        if (response.status === 202) {
          const contentType = response.headers.get('content-type')
          if (contentType?.includes('application/json')) {
            return reportBody(response, response.json() as Promise<T>)
          }
          report(response, undefined)
          return undefined as T
        }

        return reportBody(response, response.json() as Promise<T>)
      } catch (error) {
        if (error instanceof SpreeError) {
          throw error
        }

        if (!reported) report(null, undefined, error)

        const isLastAttempt = attempt >= maxAttempts - 1

        if (
          !isLastAttempt &&
          !signal?.aborted &&
          config.retryConfig &&
          shouldRetryOnNetworkError(method, config.retryConfig, hasIdempotencyKey)
        ) {
          const delay = calculateDelay(attempt, config.retryConfig)
          await sleep(delay, signal)
          continue
        }

        throw error
      }
    }

    // This should never be reached, but TypeScript needs it
    throw new Error('Unexpected end of retry loop')
  }
}
