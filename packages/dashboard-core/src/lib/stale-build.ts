/**
 * A deploy replaces the panel's hashed asset files. A tab opened before it
 * still runs the old entry module, which names chunks the server no longer
 * has, so the next lazy route or component it loads fails to import. Retrying
 * the import cannot help (the browser keeps the failed module, and the file is
 * gone); only loading the new build does. These helpers reload the page once
 * for that case and leave every other failure to the error screens.
 */

// What each engine says when a dynamic `import()` or Vite's preload of its
// dependencies fails.
const STALE_BUILD_MESSAGES = [
  /Failed to fetch dynamically imported module/i, // Chromium
  /error loading dynamically imported module/i, // Firefox
  /Importing a module script failed/i, // Safari
  /Unable to preload CSS/i, // Vite, a chunk's stylesheet
]

const RELOADED_KEY = 'spree:stale-build-reloaded'

// Where the build that is running cannot be named, a reload that fails the
// same way within this window is taken as a build that will not recover (the
// file is missing from the new build too, or the server is down), so the page
// stays and the error is shown and reported instead of reloading again.
const RELOAD_WINDOW_MS = 30_000

// However builds are named, a session reloads on its own at most this many
// times in this window. Two builds served in turn (a rollback), or host markup
// that names every response differently, cannot keep a broken page reloading.
const MAX_RELOADS = 2
const MAX_RELOADS_WINDOW_MS = 5 * 60_000

// A started reload normally ends this document within moments. One still
// alive after this long was cancelled (the browser asked whether to leave a
// form with unsaved changes and the user stayed), so the page handles its own
// errors again instead of waiting for a navigation that will not come.
const RELOAD_PENDING_MS = 5_000

let reloadStartedAt: number | undefined

/** True for the error a chunk import throws once a deploy removed the chunk. */
export function isStaleBuildError(error: unknown): boolean {
  const message =
    error instanceof Error ? error.message : typeof error === 'string' ? error : undefined
  return message !== undefined && STALE_BUILD_MESSAGES.some((pattern) => pattern.test(message))
}

/**
 * True while a reload this page started is expected to replace it, so the
 * errors it is leaving behind need neither reporting nor handling.
 */
export function isReloadingForNewBuild(): boolean {
  return reloadStartedAt !== undefined && Date.now() - reloadStartedAt < RELOAD_PENDING_MS
}

/**
 * The build this document runs, named by its module scripts: Vite hashes the
 * entry from everything it imports, so every deploy that changes a chunk gives
 * it a new URL. Every module script is part of the name, so a stable script a
 * host adds beside the entry, before or after it, cannot stand in for it.
 * Undefined where there is no such script to read.
 */
function currentBuild(): string | undefined {
  if (typeof document === 'undefined') return undefined
  const sources = Array.from(
    document.querySelectorAll<HTMLScriptElement>('script[type="module"][src]'),
    (script) => script.src,
  ).filter(Boolean)
  return sources.length > 0 ? sources.join(' ') : undefined
}

interface ReloadRecord {
  /** Every build that reloaded for a missing chunk this session, all kept: a session sees few deploys, and a forgotten build could reload again. */
  builds: string[]
  /** When each reload this session started, oldest first. */
  at: number[]
}

function readReloadRecord(): ReloadRecord {
  const raw = window.sessionStorage.getItem(RELOADED_KEY)
  const empty: ReloadRecord = { builds: [], at: [] }
  if (!raw) return empty
  try {
    const record = JSON.parse(raw) as Partial<ReloadRecord>
    return {
      builds: Array.isArray(record.builds)
        ? record.builds.filter((b) => typeof b === 'string')
        : [],
      at: Array.isArray(record.at) ? record.at.filter((t) => typeof t === 'number') : [],
    }
  } catch {
    return empty
  }
}

/**
 * Reloads the page to pick up the deployed build. Returns true when a reload
 * is under way, and false when the page must handle the error itself:
 *
 * - the browser is offline (a reload would only show its offline page);
 * - this build already reloaded once for a missing chunk this session and
 *   came back as itself (reloading again cannot change it, however much later
 *   the next failure comes);
 * - where the build cannot be named, the last reload was moments ago;
 * - the session already reloaded twice in the last five minutes, whatever the
 *   builds were called;
 * - the session cannot record the reload (without the record a missing chunk
 *   would reload the page in a loop).
 */
export function reloadForNewBuild(): boolean {
  if (isReloadingForNewBuild()) return true
  if (typeof window === 'undefined') return false
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return false

  const build = currentBuild()
  const now = Date.now()
  try {
    const record = readReloadRecord()
    const recent = record.at.filter((t) => now - t < MAX_RELOADS_WINDOW_MS)
    const last = record.at[record.at.length - 1]
    if (recent.length >= MAX_RELOADS) return false
    if (build !== undefined && record.builds.includes(build)) return false
    if (build === undefined && last !== undefined && now - last < RELOAD_WINDOW_MS) return false

    const next: ReloadRecord = {
      builds: build === undefined ? record.builds : [...record.builds, build],
      at: [...recent, now],
    }
    window.sessionStorage.setItem(RELOADED_KEY, JSON.stringify(next))
  } catch {
    return false
  }

  reloadStartedAt = now
  window.location.reload()
  return true
}

/**
 * Listens for Vite's `vite:preloadError`, which every lazy import built by
 * Vite dispatches when the chunk or one of its dependencies fails to load,
 * and reloads before the failure reaches an error screen. It listens on the
 * window it reloads, the panel's own. Returns a function that stops
 * listening. Outside a browser (a Node test importing the panel shell) there
 * is nothing to listen to, and it does nothing.
 */
export function installStaleBuildRecovery(): () => void {
  if (typeof window === 'undefined') return () => {}
  const target = window
  const onPreloadError = (event: Event) => {
    if (isStaleBuildError((event as Event & { payload?: unknown }).payload)) reloadForNewBuild()
  }
  target.addEventListener('vite:preloadError', onPreloadError)
  return () => target.removeEventListener('vite:preloadError', onPreloadError)
}

/** Test seam: forget that this page already started a reload. */
export function resetStaleBuildRecoveryForTests(): void {
  reloadStartedAt = undefined
}
