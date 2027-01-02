import { type ResourceSearch, ResourceTable } from '@spree/dashboard-core'
import type { Exchange } from '@spree/seller-sdk'
import { sellerClient } from '../api-client'
import '../tables/post-sale'

/** Every exchange on this seller's orders. Each is acted on from its order. */
export function ExchangesPage({ search }: { search: ResourceSearch }) {
  return (
    <ResourceTable<Exchange>
      tableKey="seller-exchanges"
      queryKey="seller-exchanges"
      queryFn={(params) => sellerClient().exchanges.list(params)}
      searchParams={search}
    />
  )
}
