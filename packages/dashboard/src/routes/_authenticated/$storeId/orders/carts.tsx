import {
  adminClient,
  ExportButton,
  ResourceTable,
  resourceSearchSchema,
  type TableView,
} from '@spree/dashboard-core'
import { createFileRoute } from '@tanstack/react-router'
import { useMemo } from 'react'
import { useTranslation } from 'react-i18next'
import '../../../../tables/carts'

export const Route = createFileRoute('/_authenticated/$storeId/orders/carts')({
  validateSearch: resourceSearchSchema,
  component: CartsPage,
})

/**
 * Carts that never became an order, active and abandoned. Carts with an email
 * come first, since those are the ones a merchant can follow up; the second
 * tab adds guests who have not given one.
 */
function CartsPage() {
  const { t } = useTranslation()
  const searchParams = Route.useSearch()

  const views = useMemo<TableView[]>(
    () => [
      {
        key: 'with_email',
        label: t('admin.carts.views.with_email'),
        params: { email_present: 1 },
      },
      { key: 'all', label: t('admin.carts.views.all') },
    ],
    [t],
  )

  return (
    <ResourceTable
      tableKey="carts"
      queryKey="carts"
      queryFn={(params) => adminClient.carts.list(params)}
      searchParams={searchParams}
      views={views}
      title={t('admin.nav.carts')}
      actions={(ctx) => <ExportButton type="carts" {...ctx} />}
    />
  )
}
