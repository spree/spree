import { useCurrentSeller } from './use-current-seller'

/**
 * The marketplace's timezone, as every date in this panel is read in.
 *
 * A seller keeps no clock of their own — a settlement period is decided by
 * the marketplace's day, so a timestamp rendered in whichever zone the
 * seller's browser sits in would put an earning on the wrong date for
 * anyone trading away from the marketplace.
 *
 * Falls back to the browser's zone only until `/me` arrives, matching
 * what the operator dashboard's `useStore` does.
 */
export function useStoreTimezone(): string {
  const { data: seller } = useCurrentSeller()

  return seller?.timezone ?? Intl.DateTimeFormat().resolvedOptions().timeZone ?? 'UTC'
}
