import { type ResourceSearch, ResourceTable } from '@spree/dashboard-core'
import type { Return } from '@spree/seller-sdk'
import { sellerClient } from '../api-client'
import '../tables/post-sale'

/** Every return on this seller's orders. Each is acted on from its order. */
export function ReturnsPage({ search }: { search: ResourceSearch }) {
  return (
    <ResourceTable<Return>
      tableKey="seller-returns"
      queryKey="seller-returns"
      queryFn={(params) => sellerClient().returns.list(params)}
      searchParams={search}
    />
  )
}
