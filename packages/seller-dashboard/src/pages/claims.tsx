import { type ResourceSearch, ResourceTable } from '@spree/dashboard-core'
import type { Claim } from '@spree/seller-sdk'
import { sellerClient } from '../api-client'
import '../tables/post-sale'

/** Every claim on this seller's orders. Each is acted on from its order. */
export function ClaimsPage({ search }: { search: ResourceSearch }) {
  return (
    <ResourceTable<Claim>
      tableKey="seller-claims"
      queryKey="seller-claims"
      queryFn={(params) => sellerClient().claims.list(params)}
      searchParams={search}
    />
  )
}
