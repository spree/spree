import { useResourceKey } from '@spree/dashboard-core'
import type { SellerSalesParams } from '@spree/seller-sdk'
import { useQuery } from '@tanstack/react-query'
import { sellerClient } from '../api-client'

/** This seller's sales in a period, in total and by day, beside the period before. */
export function useSales(
  params: SellerSalesParams,
  { enabled = true }: { enabled?: boolean } = {},
) {
  const queryKey = useResourceKey('dashboard', 'sales', params)

  return useQuery({
    queryKey,
    queryFn: () => sellerClient().dashboard.sales(params),
    staleTime: 5 * 60 * 1000,
    // Keeps the chart and its selected figure in place while another period
    // loads, but never one seller's figures under the next.
    placeholderData: (previous, previousQuery) =>
      previousQuery?.queryKey[1] === queryKey[1] ? previous : undefined,
    enabled,
  })
}

/** What is waiting on this seller now. Always read again, so work just done stops counting. */
export function useDashboardCounters({ enabled = true }: { enabled?: boolean } = {}) {
  return useQuery({
    queryKey: useResourceKey('dashboard', 'counters'),
    queryFn: () => sellerClient().dashboard.counters(),
    staleTime: 0,
    enabled,
  })
}
