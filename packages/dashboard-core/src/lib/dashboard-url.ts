/**
 * The absolute URL of a dashboard page, for links that leave the browser,
 * such as the ones the server puts in emails. Resolves against Vite's base,
 * as the router's basepath does, so a dashboard served under a sub-path
 * (`VITE_BASE_PATH=/dashboard/`) keeps its prefix.
 */
export function dashboardUrl(path: string): string {
  const base = new URL(import.meta.env.BASE_URL, window.location.origin)
  return new URL(path.replace(/^\/+/, ''), base).href
}
