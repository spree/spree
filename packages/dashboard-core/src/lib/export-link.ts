import { z } from 'zod/v4'

/**
 * `?export=<prefixed id>` names an export to download. Add the schema to the
 * `validateSearch` of the panel's layout route, so every page accepts it. The
 * id goes into a request path, so anything but a prefixed id is dropped.
 */
export const exportLinkSearchSchema = z.object({
  export: z
    .string()
    .regex(/^exp_[A-Za-z0-9]+$/)
    .optional()
    .catch(undefined),
})

const STORAGE_KEY = 'spree.pending-export'

/**
 * Keeps the export an email link names (`/<store or seller>/…?export=<id>`)
 * while the person signs in, which ends on the panel's landing page. Opening
 * another page while signed out drops it, so it does not come back later.
 */
export function rememberPendingExport(pathname: string, search: Record<string, unknown>) {
  // Where sign-in returns.
  if (pathname === '/') return

  // The router's location holds the search as typed, before any route checks it.
  const { export: id } = exportLinkSearchSchema.parse(search)
  try {
    if (id) {
      const tenantId = pathname.split('/')[1]
      window.sessionStorage.setItem(STORAGE_KEY, JSON.stringify({ tenantId, id }))
    } else {
      window.sessionStorage.removeItem(STORAGE_KEY)
    }
  } catch {
    // Storage can be blocked; the link then has to be opened again.
  }
}

/** The export kept for this store or seller, once. */
export function takePendingExport(tenantId: string): string | undefined {
  try {
    const pending = JSON.parse(window.sessionStorage.getItem(STORAGE_KEY) ?? 'null')
    if (pending?.tenantId !== tenantId) return undefined

    window.sessionStorage.removeItem(STORAGE_KEY)
    return pending.id
  } catch {
    return undefined
  }
}
