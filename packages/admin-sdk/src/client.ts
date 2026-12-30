import type {
  InternalRequestOptions,
  RequestCompleteEvent,
  RequestConfig,
  RequestFn,
  RetryConfig,
} from '@spree/sdk-core'
import {
  createRequestFn,
  type Extended,
  extendClient,
  resolveIdempotencyKey,
  resolveRetryConfig,
  SpreeError,
} from '@spree/sdk-core'
import { AdminClient } from './admin-client'
import type { AdminExtension } from './extensions'

export interface AdminClientConfig {
  /** Base URL of the Spree API (e.g., 'https://api.mystore.com'). Use '' for relative URLs (Vite proxy). */
  baseUrl: string
  /** Secret API key for server-to-server integrations (mutually exclusive with jwtToken) */
  secretKey?: string
  /** JWT token for admin SPA sessions (mutually exclusive with secretKey) */
  jwtToken?: string
  /** Store ID header for multi-store routing (e.g., 'store_k5nR8xLq') */
  storeId?: string
  /** Custom fetch implementation (optional, defaults to global fetch) */
  fetch?: typeof fetch
  /** Retry configuration. Enabled by default. Pass false to disable. */
  retry?: RetryConfig | false
  /**
   * Credentials mode for cross-origin requests. Defaults to `'include'` so the
   * admin refresh-token cookie is sent on `/api/v3/admin/auth/*`. Override when
   * embedding in environments where cookies should not flow.
   */
  credentials?: RequestCredentials
  /**
   * Called after every HTTP attempt, successful or not, with its timing,
   * request ID and bodies. Headers include the credentials, so redact them
   * before storing or displaying anything.
   */
  onRequestComplete?: (event: RequestCompleteEvent) => void
}

export interface Client extends AdminClient {
  /** Set or change the target store for subsequent requests (multi-store routing) */
  setStore(storeId: string): void
  /** The store id requests are currently sent for, as set by `storeId` or `setStore`. */
  getStore(): string | undefined
  /** Set JWT token for authenticated admin sessions */
  setToken(token: string): void
  /**
   * Register a callback that fires on 401 responses.
   * Return `true` to retry the original request (after refreshing the token via setToken).
   * Return `false` to let the error propagate.
   */
  onUnauthorized(handler: () => Promise<boolean>): void
  /**
   * Returns a client with a package's namespace added, built on this one
   * (see `defineAdminExtension`). This client is left as it was; both share
   * its settings, so a token or locale set on either applies to the other.
   *
   * @example
   * ```ts
   * const client = base.extend(quotes)
   * await client.quotes.get('quote_1')
   * ```
   */
  extend<Name extends string, Namespace>(
    extension: AdminExtension<Name, Namespace>,
  ): Extended<this, Name, Namespace>
}

export function createAdminClient(config: AdminClientConfig): Client {
  const baseUrl = config.baseUrl.replace(/\/$/, '')
  const fetchFn = config.fetch || fetch.bind(globalThis)
  const retryConfig = resolveRetryConfig(config.retry)
  const requestConfig: RequestConfig = {
    baseUrl,
    fetchFn,
    retryConfig,
    credentials: config.credentials ?? 'include',
    onRequestComplete: config.onRequestComplete,
  }

  let currentToken = config.jwtToken
  let currentStoreId = config.storeId
  let unauthorizedHandler: (() => Promise<boolean>) | null = null

  const basePath = '/api/v3/admin'

  const dynamicRequestFn: RequestFn = async <T>(
    method: string,
    path: string,
    options: InternalRequestOptions = {},
  ): Promise<T> => {
    const extraHeaders: Record<string, string> = {}
    // Auth endpoints are store-agnostic by design (login, refresh, setup,
    // invitation acceptance run before or between store selections), and a
    // stale store id from a previous session must never be able to 404 the
    // way back in.
    if (currentStoreId && !path.startsWith('/auth/')) {
      extraHeaders['X-Spree-Store-Id'] = currentStoreId
    }

    const mergedOptions: InternalRequestOptions = {
      ...options,
      headers: {
        ...extraHeaders,
        ...options.headers,
      },
      // Chosen here so the attempt after a renewed token carries it too: the
      // first one may have gone through with only its answer lost.
      idempotencyKey: resolveIdempotencyKey(method, options.idempotencyKey, retryConfig),
    }

    const makeRequest = () => {
      // Secret keys go in `X-Spree-Api-Key` (server-to-server integrations).
      // JWT tokens go in `Authorization: Bearer` (admin SPA sessions).
      const auth = config.secretKey
        ? { headerName: 'X-Spree-Api-Key', headerValue: config.secretKey }
        : { headerName: 'Authorization', headerValue: currentToken ? `Bearer ${currentToken}` : '' }
      const requestFn = createRequestFn(requestConfig, basePath, auth)
      return requestFn<T>(method, path, mergedOptions)
    }

    try {
      return await makeRequest()
    } catch (error) {
      // On 401, try the unauthorized handler (token refresh) and retry once
      if (
        error instanceof SpreeError &&
        error.status === 401 &&
        unauthorizedHandler &&
        !path.includes('/auth/') // Don't retry auth endpoints
      ) {
        const shouldRetry = await unauthorizedHandler()
        if (shouldRetry) {
          return makeRequest()
        }
      }
      throw error
    }
  }

  const adminClient = new AdminClient(dynamicRequestFn)
  const client = Object.create(adminClient) as Client

  client.setStore = (storeId: string) => {
    currentStoreId = storeId
  }

  client.getStore = () => currentStoreId || undefined

  client.setToken = (token: string) => {
    currentToken = token
  }

  client.onUnauthorized = (handler: () => Promise<boolean>) => {
    unauthorizedHandler = handler
  }

  client.extend = function <Name extends string, Namespace>(
    this: Client,
    extension: AdminExtension<Name, Namespace>,
  ) {
    return extendClient(this, 'admin', dynamicRequestFn, extension)
  } as Client['extend']

  return client
}
