import { ImportWizardDialog as SharedImportWizardDialog } from '@spree/dashboard-core'
import { useNavigate } from '@tanstack/react-router'
import { importTypeDestination, importTypeKey } from '../../../lib/import-types'
import { OrderNumberSuggestion } from './order-number-suggestion'

interface ImportWizardDialogProps {
  /** Prefixed id of the import to drive; `null` keeps the dialog closed. */
  importId: string | null
  onClose: () => void
  /**
   * Where "View records" goes, overriding the type's default destination. A
   * page that owns the records sends the merchant back to itself rather than
   * to an index that does not list them.
   */
  destination?: { to: string; params?: Record<string, string> }
}

/**
 * The shared import wizard, pointed at this dashboard's routes.
 *
 * The wizard itself lives in `@spree/dashboard-core` so the seller panel
 * renders the same one. All this adds is where "View records" goes, which is
 * the single thing that cannot be shared: the two panels file their catalogs
 * under different route trees.
 */
export function ImportWizardDialog({ importId, onClose, destination }: ImportWizardDialogProps) {
  const navigate = useNavigate()

  return (
    <SharedImportWizardDialog
      importId={importId}
      onClose={onClose}
      renderResults={(imp) =>
        importTypeKey(imp.type) === 'orders' ? <OrderNumberSuggestion imp={imp} /> : null
      }
      onViewRecords={(type, imp) => {
        const { to, params } = destination ?? importTypeDestination(type, imp)
        navigate({
          to,
          params: (prev: Record<string, string>) => ({ ...prev, ...params }),
        } as never)
      }}
    />
  )
}
