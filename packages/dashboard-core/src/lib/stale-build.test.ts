import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { addErrorReporter, reportCaughtError } from './error-reporting'
import {
  installStaleBuildRecovery,
  isReloadingForNewBuild,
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

    it('reloads again once the window has passed, where the build cannot be named', () => {
      const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
      expect(reloadForNewBuild()).toBe(true)
      resetStaleBuildRecoveryForTests()

      now.mockReturnValue(1_000_000 + 31_000)
      expect(reloadForNewBuild()).toBe(true)
      expect(reload).toHaveBeenCalledTimes(2)
    })

    describe('with the build named by its entry module', () => {
      let entry: string
      beforeEach(() => {
        entry = 'https://example.com/dashboard/assets/index-A1.js'
        vi.stubGlobal('document', {
          querySelectorAll: (selector: string) =>
            selector === 'script[type="module"][src]'
              ? [{ src: 'https://example.com/host-analytics.js' }, { src: entry }]
              : [],
        })
      })

      it('never reloads the same build twice, however much later it fails again', () => {
        const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
        expect(reloadForNewBuild()).toBe(true)
        // The reload came back as the same build: the chunk is broken in it.
        resetStaleBuildRecoveryForTests()

        now.mockReturnValue(1_000_000 + 10 * 60_000)
        expect(reloadForNewBuild()).toBe(false)
        expect(reload).toHaveBeenCalledTimes(1)
      })

      it('reloads again once a later deploy brought a new build, whatever scripts the host adds before the entry', () => {
        expect(reloadForNewBuild()).toBe(true)
        resetStaleBuildRecoveryForTests()

        entry = 'https://example.com/dashboard/assets/index-B2.js'
        expect(reloadForNewBuild()).toBe(true)
        expect(reload).toHaveBeenCalledTimes(2)
      })
    })

    describe('the session cap', () => {
      let entry: string
      beforeEach(() => {
        entry = 'https://example.com/dashboard/assets/index-A1.js'
        vi.stubGlobal('document', {
          querySelectorAll: () => [{ src: entry }],
        })
      })

      it('stops two builds served in turn from reloading each other', () => {
        const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
        expect(reloadForNewBuild()).toBe(true) // A reloads, comes back as B
        resetStaleBuildRecoveryForTests()
        entry = 'https://example.com/dashboard/assets/index-B2.js'
        now.mockReturnValue(1_000_000 + 60_000)
        expect(reloadForNewBuild()).toBe(true) // B reloads, a rollback serves A
        resetStaleBuildRecoveryForTests()
        entry = 'https://example.com/dashboard/assets/index-A1.js'
        now.mockReturnValue(1_000_000 + 120_000)

        expect(reloadForNewBuild()).toBe(false)
        expect(reload).toHaveBeenCalledTimes(2)
      })

      it('caps reloads when every response names the build differently', () => {
        const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
        for (let i = 0; i < 3; i += 1) {
          entry = `https://example.com/dashboard/assets/index-${i}.js?v=${i}`
          now.mockReturnValue(1_000_000 + i * 60_000)
          reloadForNewBuild()
          resetStaleBuildRecoveryForTests()
        }

        expect(reload).toHaveBeenCalledTimes(2)
      })

      it('lets a later deploy reload again once the window has passed', () => {
        const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
        reloadForNewBuild()
        resetStaleBuildRecoveryForTests()
        entry = 'https://example.com/dashboard/assets/index-B2.js'
        reloadForNewBuild()
        resetStaleBuildRecoveryForTests()

        entry = 'https://example.com/dashboard/assets/index-C3.js'
        now.mockReturnValue(1_000_000 + 6 * 60_000)
        expect(reloadForNewBuild()).toBe(true)
        expect(reload).toHaveBeenCalledTimes(3)
      })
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
      const uninstall = installStaleBuildRecovery()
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
      const uninstall = installStaleBuildRecovery()
      window.dispatchEvent(
        Object.assign(new Event('vite:preloadError'), { payload: new Error('boom') }),
      )
      uninstall()

      expect(reload).not.toHaveBeenCalled()
    })
  })

  describe('a cancelled reload', () => {
    it('stops counting as under way, so the page handles its errors again', () => {
      const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
      expect(reloadForNewBuild()).toBe(true)
      expect(isReloadingForNewBuild()).toBe(true)

      // The user chose to stay on a form with unsaved changes.
      now.mockReturnValue(1_000_000 + 6_000)
      expect(isReloadingForNewBuild()).toBe(false)
      // Within the window a second reload is refused rather than looping...
      expect(reloadForNewBuild()).toBe(false)

      // ...and once it has passed the page may try again.
      now.mockReturnValue(1_000_000 + 31_000)
      expect(reloadForNewBuild()).toBe(true)
      expect(reload).toHaveBeenCalledTimes(2)
    })
  })

  describe('reportCaughtError', () => {
    const reportWith = (error: unknown) => {
      const reporter = vi.fn()
      const remove = addErrorReporter('stale-build-test', reporter)
      reportCaughtError(error)
      remove()
      return reporter
    }

    it('skips a stale chunk while the page is reloading into the new build', () => {
      reloadForNewBuild()

      expect(reportWith(chunkError())).not.toHaveBeenCalled()
    })

    it('never starts a reload itself, so an isolated boundary cannot restart the panel', () => {
      const error = chunkError()

      expect(reportWith(error)).toHaveBeenCalledWith(error, undefined)
      expect(reload).not.toHaveBeenCalled()
    })

    it('reports a stale chunk again once a cancelled reload has lapsed', () => {
      const now = vi.spyOn(Date, 'now').mockReturnValue(1_000_000)
      reloadForNewBuild()
      now.mockReturnValue(1_000_000 + 6_000)

      const error = chunkError()
      expect(reportWith(error)).toHaveBeenCalledWith(error, undefined)
    })
  })
})
