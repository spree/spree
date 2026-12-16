import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { addErrorReporter, reportCaughtError } from './error-reporting'
import {
  installStaleBuildRecovery,
  isStaleBuildError,
  reloadForNewBuild,
  resetStaleBuildRecoveryForTests,
} from './stale-build'

const chunkError = () =>
  new TypeError(
    'Failed to fetch dynamically imported module: https://example.com/dashboard/assets/sign-up-B0FrLIoz.js',
  )

// The suite runs in Node: a window is an event target with a session store
// and a location that can reload.
function fakeWindow(reload: () => void) {
  const stored = new Map<string, string>()
  const sessionStorage = {
    getItem: (key: string) => stored.get(key) ?? null,
    setItem: (key: string, value: string) => {
      stored.set(key, value)
    },
    clear: () => stored.clear(),
  }
  return Object.assign(new EventTarget(), { location: { reload }, sessionStorage })
}

describe('stale build recovery', () => {
  const reload = vi.fn()
  let window: ReturnType<typeof fakeWindow>
  let navigator: { onLine: boolean }

  beforeEach(() => {
    resetStaleBuildRecoveryForTests()
    reload.mockReset()
    window = fakeWindow(reload)
    navigator = { onLine: true }
    vi.stubGlobal('window', window)
    vi.stubGlobal('navigator', navigator)
  })

  afterEach(() => {
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  describe('isStaleBuildError', () => {
    it.each([
      'Failed to fetch dynamically imported module: https://x/a.js',
      'error loading dynamically imported module: https://x/a.js',
      'Importing a module script failed.',
      'Unable to preload CSS for /assets/a.css',
    ])('recognizes "%s"', (message) => {
      expect(isStaleBuildError(new TypeError(message))).toBe(true)
    })

    it('leaves other errors alone', () => {
      expect(isStaleBuildError(new Error('boom'))).toBe(false)
      expect(isStaleBuildError(undefined)).toBe(false)
      expect(isStaleBuildError({ message: 'Failed to fetch dynamically imported module' })).toBe(
        false,
      )
    })
  })

  describe('reloadForNewBuild', () => {
    it('reloads once and reports the reload as under way afterwards', () => {
      expect(reloadForNewBuild()).toBe(true)
      expect(reloadForNewBuild()).toBe(true)
      expect(reload).toHaveBeenCalledTimes(1)
    })

    it('refuses a second reload moments after the last, so a missing chunk cannot loop', () => {
      expect(reloadForNewBuild()).toBe(true)
      // The new document starts with a fresh module but the same session.
      resetStaleBuildRecoveryForTests()

      expect(reloadForNewBuild()).toBe(false)
      expect(reload).toHaveBeenCalledTimes(1)
    })

    it('reloads again once the window has passed', () => {
      const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
      expect(reloadForNewBuild()).toBe(true)
      resetStaleBuildRecoveryForTests()

      now.mockReturnValue(1_000_000 + 31_000)
      expect(reloadForNewBuild()).toBe(true)
      expect(reload).toHaveBeenCalledTimes(2)
    })

    it('does not reload while offline', () => {
      navigator.onLine = false

      expect(reloadForNewBuild()).toBe(false)
      expect(reload).not.toHaveBeenCalled()
    })

    it('does not reload when the session cannot record it', () => {
      window.sessionStorage.setItem = () => {
        throw new Error('blocked')
      }

      expect(reloadForNewBuild()).toBe(false)
      expect(reload).not.toHaveBeenCalled()
    })
  })

  describe('installStaleBuildRecovery', () => {
    it("reloads on Vite's preload error and stops when removed", () => {
      const uninstall = installStaleBuildRecovery(window as unknown as Window)
      const event = Object.assign(new Event('vite:preloadError', { cancelable: true }), {
        payload: chunkError(),
      })
      window.dispatchEvent(event)

      expect(reload).toHaveBeenCalledTimes(1)
      // Left uncancelled, so the import still rejects and nothing renders a missing module.
      expect(event.defaultPrevented).toBe(false)

      uninstall()
      resetStaleBuildRecoveryForTests()
      window.sessionStorage.clear()
      window.dispatchEvent(Object.assign(new Event('vite:preloadError'), { payload: chunkError() }))
      expect(reload).toHaveBeenCalledTimes(1)
    })

    it('does nothing outside a browser', () => {
      vi.stubGlobal('window', undefined)

      expect(() => installStaleBuildRecovery()()).not.toThrow()
    })

    it('ignores preload errors of another kind', () => {
      const uninstall = installStaleBuildRecovery(window as unknown as Window)
      window.dispatchEvent(
        Object.assign(new Event('vite:preloadError'), { payload: new Error('boom') }),
      )
      uninstall()

      expect(reload).not.toHaveBeenCalled()
    })
  })

  describe('reportCaughtError', () => {
    it('reloads instead of reporting a stale chunk', () => {
      const reporter = vi.fn()
      const remove = addErrorReporter('stale-build-test', reporter)

      reportCaughtError(chunkError())
      remove()

      expect(reload).toHaveBeenCalledTimes(1)
      expect(reporter).not.toHaveBeenCalled()
    })

    it('reports a stale chunk the reload did not fix', () => {
      window.sessionStorage.setItem('spree:stale-build-reloaded-at', String(Date.now()))
      const reporter = vi.fn()
      const remove = addErrorReporter('stale-build-test', reporter)

      const error = chunkError()
      reportCaughtError(error)
      remove()

      expect(reload).not.toHaveBeenCalled()
      expect(reporter).toHaveBeenCalledWith(error, undefined)
    })
  })
})
