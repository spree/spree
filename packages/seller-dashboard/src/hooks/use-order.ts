import {
  Subject,
  usePermissions,
  useResourceKey,
  useResourceKeyBuilder,
} from '@spree/dashboard-core'
import { toastManager } from '@spree/dashboard-ui'
import type { Order } from '@spree/seller-sdk'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { sellerClient } from '../api-client'

/** One order, with everything the page renders about it. */
export function useOrder(orderId: string) {
  return useQuery({
    queryKey: useResourceKey('seller-order', orderId),
    // The shares of the basket's payment and the buyer's checkout answers are
    // expand-gated; the payment and checkout details cards read them, and the
    // item lists read what the buyer wrote on each line.
    queryFn: () =>
      sellerClient().orders.get(orderId, {
        expand: ['payment_splits', 'custom_fields', 'items.custom_fields'],
      }),
    enabled: !!orderId,
  })
}

/** Whether this member may change orders, rather than only read them. */
export function useCanUpdateOrder() {
  return usePermissions().permissions.can('update', Subject.Order)
}

/** Withdrawing from an order this seller cannot fulfil. */
export function useCancelOrder(orderId: string) {
  return useOrderMutation(
    orderId,
    (params?: {
      cancel_reason_id?: string
      cancel_note?: string
      refund_payments?: boolean
      notify_customer?: boolean
    }) => sellerClient().orders.cancel(orderId, params),
  )
}

/** The seller's working note, and what the buyer asked for. */
export function useUpdateOrderNotes(orderId: string) {
  return useOrderMutation(orderId, (params: { customer_note?: string; internal_note?: string }) =>
    sellerClient().orders.notes.update(orderId, params),
  )
}

/**
 * A write against the order itself. Refreshes the order and the list behind
 * it — a canceled order reads differently in both places.
 */
export function useOrderMutation<TParams, TResult = Order>(
  orderId: string,
  mutationFn: (params: TParams) => Promise<TResult>,
) {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useMutation({
    mutationFn,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: buildKey('seller-order', orderId) })
      queryClient.invalidateQueries({ queryKey: buildKey('seller-orders') })
    },
    onError: (error) => {
      toastManager.add({
        type: 'error',
        title: error instanceof Error ? error.message : String(error),
      })
    },
  })
}
