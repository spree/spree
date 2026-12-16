import type { PanelImport } from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
  toastManager,
} from '@spree/dashboard-ui'
import { HashIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { useStoreSettings, useUpdateStoreSettings } from '../../../hooks/use-store-settings'

/**
 * After an orders import: imported orders keep their old numbers, so Spree's
 * own should start above them, with a gap. Offered only while the store's
 * numbering is below the suggestion; applying it moves numbering forward.
 */
export function OrderNumberSuggestion({ imp }: { imp: PanelImport }) {
  const { t } = useTranslation()
  const { data: store } = useStoreSettings()
  const update = useUpdateStoreSettings()
  const suggestion = imp.suggested_order_number_start

  if (!suggestion || !store) return null
  const current = Number(store.order_number_sequence_start ?? 0)
  const applied = current >= suggestion

  async function apply() {
    try {
      await update.mutateAsync({ order_number_sequence_start: suggestion ?? undefined })
      toastManager.add({
        type: 'success',
        title: t('admin.orders.imported_numbers.applied', { start: suggestion }),
      })
    } catch (error) {
      toastManager.add({
        type: 'error',
        title: error instanceof Error ? error.message : String(error),
      })
    }
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <HashIcon className="size-4" />
          {t('admin.orders.imported_numbers.title')}
        </CardTitle>
        <CardDescription>
          {t('admin.orders.imported_numbers.description', { start: suggestion })}
        </CardDescription>
      </CardHeader>
      <CardContent>
        {applied ? (
          <p className="text-muted-foreground text-base">
            {t('admin.orders.imported_numbers.already', { start: current })}
          </p>
        ) : (
          <Button variant="outline" onClick={apply} disabled={update.isPending}>
            {t('admin.orders.imported_numbers.apply', { start: suggestion })}
          </Button>
        )}
      </CardContent>
    </Card>
  )
}
