import { cn, tabPillClassName, tabTrackClassName } from '@spree/dashboard-ui'
import { Link, type LinkProps, useLocation, useRouter } from '@tanstack/react-router'
import type { ReactNode } from 'react'
import { Slot } from './slot'

export interface PageTab {
  /** Stable key used for React lists. */
  key: string
  /** Visible label. */
  label: ReactNode
  /** Link target — same shape as TanStack Router <Link>. */
  to: LinkProps['to']
  /** Path/search params for the target route. */
  params?: LinkProps['params']
  search?: LinkProps['search']
  /**
   * Match strategy. `"exact"` (default) matches only when the pathname is
   * identical; `"prefix"` matches when the current pathname starts with `to`.
   */
  match?: 'exact' | 'prefix'
}

interface PageTabsProps {
  tabs: PageTab[]
  /** Slot name for plugin-injected tabs. Default `'page.tabs'`. */
  slotName?: string
  /** Slot context. Receives `{ tabs }` so plugins can inspect built-ins. */
  slotContext?: Record<string, unknown>
  className?: string
}

/**
 * Sub-route–aware tab strip. Each tab is a TanStack Router `<Link>`; the
 * active tab is the one whose `to` matches the current pathname.
 *
 * Replaces `shared/_page_tabs.html.erb` and the various `_*_nav.html.erb`
 * partials. Plugins extend by registering into the `page.tabs` slot.
 */
export function PageTabs({ tabs, slotName = 'page.tabs', slotContext, className }: PageTabsProps) {
  const location = useLocation()
  const router = useRouter()

  return (
    <nav
      className={cn(
        'inline-flex w-fit max-w-full items-center gap-1 overflow-x-auto',
        tabTrackClassName,
        className,
      )}
    >
      {tabs.map((tab) => {
        // Resolve to an absolute pathname so prefix-mode doesn't match every tab
        // when `to` is an object/relative form. Mirrors what <Link> itself does.
        const target =
          typeof tab.to === 'string'
            ? tab.to
            : // Same literal-route caveat as the <Link> below: `to` is unknown
              // at this generic call site.
              router.buildLocation({ to: tab.to as never, params: tab.params, search: tab.search })
                .pathname
        const active =
          tab.match === 'prefix'
            ? location.pathname.startsWith(target)
            : location.pathname === target
        return (
          <Link
            key={tab.key}
            // <Link> generics need a literal route path; PageTab is a generic
            // declarative API where `to` is unknown at this site.
            to={tab.to as never}
            params={tab.params}
            search={tab.search}
            className={cn(
              'inline-flex min-h-7 shrink-0 items-center rounded-full px-4 py-1 font-medium text-base transition-colors',
              active
                ? cn(tabPillClassName, 'text-foreground')
                : 'text-muted-foreground hover:bg-accent-strong hover:text-foreground dark:hover:bg-accent',
            )}
          >
            {tab.label}
          </Link>
        )
      })}
      <Slot name={slotName} context={{ tabs, ...slotContext }} />
    </nav>
  )
}
