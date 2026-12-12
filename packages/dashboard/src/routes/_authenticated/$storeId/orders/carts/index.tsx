import {
  adminClient,
  ExportButton,
  ResourceTable,
  resourceSearchSchema,
} from '@spree/dashboard-core'
import { createFileRoute } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import '../../../../../tables/carts'

export const Route = createFileRoute('/_authenticated/$storeId/orders/carts/')({
  validateSearch: resourceSearchSchema,
  component: CartsPage,
})

/**
 * Carts that never became an order, active and abandoned.
 */
function CartsPage() {
  const { t } = useTranslation()
  const searchParams = Route.useSearch()

  return (
    <ResourceTable
      tableKey="carts"
      queryKey="carts"
      queryFn={(params) => adminClient.carts.list(params)}
      searchParams={searchParams}
      title={t('admin.nav.carts')}
      actions={(ctx) => <ExportButton type="carts" {...ctx} />}
    />
  )
}
