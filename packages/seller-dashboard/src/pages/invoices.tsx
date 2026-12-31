import { ExportButton, type ResourceSearch, ResourceTable } from '@spree/dashboard-core'
import type { Invoice } from '@spree/seller-sdk'
import { sellerClient } from '../api-client'
import '../tables/invoices'

/**
 * Invoices on this seller's orders, issued in their name, and the commission
 * invoices the marketplace issued them. Uploaded from each order's page.
 */
export function InvoicesPage({ search }: { search: ResourceSearch }) {
  return (
    <ResourceTable<Invoice>
      tableKey="seller-invoices"
      queryKey="invoices"
      queryFn={(params) => sellerClient().invoices.list(params)}
      searchParams={search}
      actions={(ctx) => <ExportButton type="invoices" {...ctx} />}
    />
  )
}
