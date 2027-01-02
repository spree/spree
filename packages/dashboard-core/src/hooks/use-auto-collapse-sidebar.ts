import { useSidebar } from '@spree/dashboard-ui'
import { useLayoutEffect, useRef } from 'react'

/**
 * Collapses the primary sidebar to its icon rail while `active` is true, and
 * restores the previous state when it goes false.
 *
 * Used by the settings area, where a second full-width nav appears beside the
 * primary one: two stacked 220px columns leave the settings forms squeezed, so
 * the primary nav folds down to icons for the duration.
 *
 * Only the entering and leaving transitions are driven — a manual toggle while
 * `active` stays true is left alone, and is what gets remembered on the way
 * out, so the merchant always keeps the last word.
 */
export function useAutoCollapseSidebar(active: boolean) {
  // Transient on purpose: this collapse is the app's doing, not the
  // merchant's, so it must not overwrite their remembered preference.
  const { open, setOpenTransient, isMobile } = useSidebar()
  // Reading `open` through a ref keeps it out of the effect's dependencies:
  // the effect must run on the `active` edges only, never on every toggle.
  const openRef = useRef(open)
  openRef.current = open
  const restoreTo = useRef<boolean | null>(null)

  const mounted = useRef(false)

  // A layout effect, and no transition on mount: a cold load straight into
  // settings starts with the rail collapsed, instead of animating it shut
  // while the whole page slides sideways. Entering settings from another
  // page still animates, because the user asked for that movement.
  useLayoutEffect(() => {
    const firstRun = !mounted.current
    mounted.current = true
    // On mobile the primary nav is an overlay sheet, not a column competing
    // for width, so there is nothing to reclaim. Undo any collapse this hook
    // already made before bailing out: `useIsMobile` reports false on its
    // first render, so a phone loading straight into settings collapses the
    // rail and only then learns it is mobile. Dropping the snapshot without
    // restoring would strand the rail collapsed for the whole session.
    if (isMobile) {
      if (restoreTo.current) setOpenTransient(true)
      restoreTo.current = null
      return
    }

    if (active) {
      // Only snapshot on the way in. Re-running while already active (e.g.
      // navigating between two settings pages) must not re-capture a state
      // this hook itself imposed.
      if (restoreTo.current === null) restoreTo.current = openRef.current
      if (openRef.current) {
        if (firstRun) skipSidebarTransition()
        setOpenTransient(false)
      }
      return
    }

    if (restoreTo.current !== null) {
      const wasOpenOnEntry = restoreTo.current
      restoreTo.current = null
      // Restore only if the rail is still collapsed — i.e. still as this hook
      // left it. A merchant who expanded it during settings has said what they
      // want, and forcing the entry-time value back would overrule them.
      if (wasOpenOnEntry && !openRef.current) setOpenTransient(true)
    }
  }, [active, isMobile, setOpenTransient])
}

// `data-sidebar-instant` turns off the rail's width transition (see
// `Sidebar` in dashboard-ui) until the collapsed width has been painted.
function skipSidebarTransition() {
  const root = document.documentElement
  root.dataset.sidebarInstant = ''
  requestAnimationFrame(() => requestAnimationFrame(() => delete root.dataset.sidebarInstant))
}
