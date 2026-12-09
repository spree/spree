import { SpreeError } from '@spree/admin-sdk'
import { SELLER_PAYOUT_STATUSES, subsetOf } from '@spree/core'
import {
  adminClient,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { toastManager } from '@spree/dashboard-ui'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'

/**
 * A settlement the sweep has written but nobody has confirmed. The workflow
 * accepts exactly these, so offering the action on anything else would
 * promise a move the server refuses.
 */
export const OWED_PAYOUT_STATUSES = subsetOf(SELLER_PAYOUT_STATUSES, [
  'pending',
  'processing',
  'unresolved',
])

/** Where one seller stands with the marketplace, one row per currency. */
export function useSellerBalances(sellerId: string | undefined) {
  return useQuery({
    queryKey: useResourceKey('sellers', sellerId ?? 'noop', 'balances'),
    queryFn: () => adminClient.sellers.balances(sellerId as string),
    enabled: !!sellerId,
  })
}

export function usePayout(payoutId: string) {
  return useQuery({
    queryKey: useResourceKey('seller-payouts', payoutId),
    queryFn: () => adminClient.sellerPayouts.get(payoutId),
    enabled: !!payoutId,
  })
}

/**
 * The earnings one settlement covers, or the ones one order produced.
 *
 * Read through the transfers list rather than off the payout: a settlement
 * carries only the count, and a monthly one can hold hundreds of rows that
 * only this page wants.
 *
 * Paged rather than capped. The server clamps `limit` at 100, so a sweep
 * covering more than that would otherwise render a page and call it the
 * whole settlement — on the screen whose purpose is tracing a bank figure
 * back to the sales behind it.
 */
export function useSellerTransfers(
  filter: { payout_id_eq?: string; order_id_eq?: string },
  page = 1,
) {
  const key = filter.payout_id_eq ?? filter.order_id_eq ?? 'all'

  return useQuery({
    queryKey: useResourceKey('seller-transfers', key, String(page)),
    queryFn: () => adminClient.sellerTransfers.list({ ...filter, limit: 100, page }),
    enabled: !!(filter.payout_id_eq || filter.order_id_eq),
    placeholderData: (previous) => previous,
  })
}

/**
 * The operator saying a bank transfer went out.
 *
 * What the built-in payout provider waits for: it records what to send and is
 * then told it went, with the reference it went out under.
 */
export function useCompletePayout(payoutId: string) {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useResourceMutation({
    mutationFn: (params: { reference?: string }) =>
      adminClient.sellerPayouts.complete(payoutId, params),
    invalidate: [['seller-payouts'], ['seller-payouts', payoutId], ['sellers']],
    successMessage: i18n.t('admin.payouts.marked_paid'),
    // The dialog has no form to hang a refusal on, and a reference another
    // payout already holds is refused field by field.
    showValidationErrors: true,
    // A field-level 422 skips the shared invalidation, but a payout refused
    // because it can no longer be paid (failed since the page loaded) is
    // exactly the case where the cached status is stale.
    onError: () => {
      queryClient.invalidateQueries({ queryKey: buildKey('seller-payouts') })
    },
  })
}

/**
 * Settles a seller now, sweeping what they are owed into a payout per
 * currency.
 *
 * What the `manual` interval means — the scheduled sweep skips those sellers
 * — and the way to pay anyone early.
 *
 * "Nothing to settle" arrives as a 422, which `useResourceMutation`
 * deliberately never toasts: that suppression is for forms that render the
 * message inline instead. This is a button with no form behind it, so the
 * reason is surfaced here or nowhere, and an operator who clicks Settle and
 * sees nothing happen has been told less than the server said.
 */
export function useSettleSeller(sellerId: string) {
  return useResourceMutation({
    mutationFn: () => adminClient.sellers.settle(sellerId),
    invalidate: [['seller-payouts'], ['seller-transfers'], ['sellers', sellerId, 'balances']],
    successMessage: i18n.t('admin.payouts.settled'),
    onError: (error) => {
      const message = error instanceof SpreeError ? error.message : null

      toastManager.add({
        type: 'error',
        title: message || i18n.t('admin.payouts.settle_failed'),
      })
    },
  })
}

/**
 * The payments a split checkout was paid with.
 *
 * Narrowed with `fields`, not just `expand`: the group serializer renders the
 * orders it holds through the full admin order serializer, so a five-seller
 * basket would otherwise pull five complete sibling orders — items, addresses
 * and fulfillments included — to read one payments array.
 */
export function useOrderGroup(orderGroupId: string | null | undefined) {
  return useQuery({
    queryKey: useResourceKey('order-groups', orderGroupId ?? 'noop', 'payments'),
    queryFn: () =>
      adminClient.orderGroups.get(orderGroupId as string, {
        fields: ['payments', 'number'],
        expand: ['payments.payment_method', 'payments.capture_events', 'payments.refunds'],
      }),
    enabled: !!orderGroupId,
  })
}
