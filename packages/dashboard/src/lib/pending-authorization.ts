const STORAGE_KEY = 'spree.pending-authorization'

const CONSENT_PATH = /^\/(?:connect|[^/]+\/oauth\/authorize)\/?$/

export interface PendingAuthorization {
  /** Null when the person still has to choose the store. */
  storeId: string | null
  search: Record<string, unknown>
}

/**
 * Keeps an application's request to connect while the person signs in. Every
 * way of signing in ends on the landing page, some after leaving the site, so
 * the request would otherwise be lost.
 *
 * Opening another page while signed out drops an earlier request, so it does
 * not come back later. The landing page keeps it, being where sign-in returns.
 */
export function rememberAuthorization(pathname: string, search: Record<string, unknown>) {
  if (!CONSENT_PATH.test(pathname)) {
    if (pathname !== '/') forgetAuthorization()
    return
  }

  const [first, second] = pathname.split('/').filter(Boolean)
  const pending: PendingAuthorization = { storeId: second ? (first ?? null) : null, search }
  try {
    window.sessionStorage.setItem(STORAGE_KEY, JSON.stringify(pending))
  } catch {
    // Storage can be blocked; the person then starts again from the application.
  }
}

export function pendingAuthorization(): PendingAuthorization | null {
  try {
    const raw = window.sessionStorage.getItem(STORAGE_KEY)
    return raw ? (JSON.parse(raw) as PendingAuthorization) : null
  } catch {
    return null
  }
}

export function forgetAuthorization() {
  try {
    window.sessionStorage.removeItem(STORAGE_KEY)
  } catch {
    // Nothing was stored either.
  }
}
