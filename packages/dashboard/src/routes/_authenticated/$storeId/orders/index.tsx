import {
  adminClient,
  ExportButton,
  ImportButton,
  ResourceTable,
  resourceSearchSchema,
  Subject,
} from '@spree/dashboard-core'
import { Button } from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, Link } from '@tanstack/react-router'
import type { z } from 'zod/v4'
import { ImportWizardDialog } from '../../../../components/spree/imports/import-wizard-dialog'
import {
  importWizardSearchSchema,
  useImportWizardSearch,
} from '../../../../components/spree/imports/import-wizard-search'
import '../../../../tables/orders'

// `import` names the import whose wizard is open over the list: historical
// orders from another platform come in here.
const ordersSearchSchema = resourceSearchSchema.extend(importWizardSearchSchema.shape)

export const Route = createFileRoute('/_authenticated/$storeId/orders/')({
  validateSearch: ordersSearchSchema,
  component: OrdersPage,
})

function OrdersPage() {
  const searchParams = Route.useSearch() as z.infer<typeof ordersSearchSchema>
  const { storeId } = Route.useParams()
  const wizard = useImportWizardSearch(searchParams)

  return (
    <>
      <ResourceTable
        tableKey="orders"
        queryKey="orders"
        queryFn={(params) => adminClient.orders.list(params)}
        searchParams={searchParams}
        defaultParams={{ complete: 1, expand: ['channel'] }}
        actions={(ctx) => (
          <>
            <ImportButton
              type="orders"
              subject={Subject.Order}
              onCreated={(imp) => wizard.open(imp.id)}
            />
            <ExportButton type="orders" {...ctx} />
            <Button size="sm" className="h-[2.125rem]" asChild>
              <Link to="/$storeId/orders/new" params={{ storeId }}>
                <PlusIcon className="size-4" />
                New Order
              </Link>
            </Button>
          </>
        )}
      />
      <ImportWizardDialog importId={wizard.importId} onClose={wizard.close} />
    </>
  )
}
