import type { StockLevel } from '@spree/admin-sdk'
import {
  adminClient,
  ImportButton,
  ResourceTable,
  resourceSearchSchema,
  Subject,
} from '@spree/dashboard-core'
import { createFileRoute } from '@tanstack/react-router'
import { ImportWizardDialog } from '../../../../components/spree/imports/import-wizard-dialog'
import {
  importWizardSearchSchema,
  useImportWizardSearch,
} from '../../../../components/spree/imports/import-wizard-search'
import '../../../../tables/stock-levels'

const inventorySearchSchema = resourceSearchSchema.extend({
  ...importWizardSearchSchema.shape,
})

export const Route = createFileRoute('/_authenticated/$storeId/inventory/')({
  validateSearch: inventorySearchSchema,
  component: InventoryPage,
})

function InventoryPage() {
  const search = Route.useSearch()
  const wizard = useImportWizardSearch(search)

  return (
    <>
      <ResourceTable<StockLevel>
        tableKey="stock-levels"
        queryKey="stock-levels"
        queryFn={(params) => adminClient.stockLevels.list(params)}
        searchParams={search}
        actions={
          <ImportButton
            type="stock_levels"
            subject={Subject.StockLevel}
            onCreated={(imp) => wizard.open(imp.id)}
          />
        }
      />
      <ImportWizardDialog importId={wizard.importId} onClose={wizard.close} />
    </>
  )
}
