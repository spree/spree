import { PageHeader } from '@spree/dashboard-core'
import { Alert, AlertDescription } from '@spree/dashboard-ui'
import { InfoIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate, useRouter } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import {
  StockTransferForm,
  type StockTransferFormValues,
} from '../../../../../components/spree/stock-transfer-form'
import { useStockTransfer, useUpdateStockTransfer } from '../../../../../hooks/use-stock-transfers'

export const Route = createFileRoute('/_authenticated/$storeId/transfers/$transferId/edit')({
  component: EditStockTransferPage,
})

function EditStockTransferPage() {
  const { t } = useTranslation()
  const { storeId, transferId } = Route.useParams()
  const navigate = useNavigate()
  const router = useRouter()
  const { data: transfer, isLoading } = useStockTransfer(transferId)
  const updateMutation = useUpdateStockTransfer(transferId)

  const backToTransfer = () => {
    // The edit page is opened from its detail page, so step back to that entry
    // rather than pushing a second copy: the back button would otherwise land
    // on this form again (#15389). A deep link has nothing to return to.
    if (router.history.canGoBack()) return router.history.back()
    navigate({
      to: '/$storeId/transfers/$transferId',
      params: { storeId, transferId },
      replace: true,
    })
  }

  if (isLoading || !transfer) {
    return <div className="p-4 text-muted-foreground text-base">{t('admin.common.loading')}</div>
  }

  // The endpoint refuses the write past draft, so the screen says so rather
  // than offering a form whose Save cannot succeed. Reachable by URL even
  // though the header hides the button once the transfer is packed.
  if (!transfer.editable) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader
          title={t('admin.stock_transfers.edit_title', { number: transfer.number })}
          backTo={`transfers/${transferId}`}
        />
        <Alert>
          <InfoIcon />
          <AlertDescription>{t('admin.stock_transfers.errors.not_editable')}</AlertDescription>
        </Alert>
      </div>
    )
  }

  async function handleSubmit(values: StockTransferFormValues) {
    const saved = await updateMutation
      .mutateAsync({
        source_location_id: values.sourceId,
        destination_location_id: values.destinationId,
        // Cleared rather than omitted: an emptied field has to survive the
        // round trip, and omitting it would leave the old value in place.
        reference: values.reference.trim() || null,
        notes: values.notes.trim() || null,
        items: values.lines.map((line) => ({
          variant_id: line.variant.id,
          quantity_shipped: line.quantity,
        })),
      })
      .catch(() => undefined)
    if (!saved) return

    backToTransfer()
  }

  return (
    <StockTransferForm
      title={t('admin.stock_transfers.edit_title', { number: transfer.number })}
      backTo={`transfers/${transferId}`}
      initial={{
        sourceId: transfer.source_location_id ?? '',
        destinationId: transfer.destination_location_id ?? '',
        reference: transfer.reference ?? '',
        notes: transfer.notes ?? '',
        // The saved lines carry the same four facts a search result does,
        // under their own names.
        lines: (transfer.items ?? []).map((item) => ({
          variant: {
            id: item.variant_id ?? '',
            sku: item.variant_sku,
            product_name: item.variant_name,
            thumbnail_url: item.thumbnail_url,
          },
          quantity: item.quantity_shipped,
        })),
      }}
      submitLabel={t('admin.actions.save')}
      pendingLabel={t('admin.actions.saving')}
      pending={updateMutation.isPending}
      onSubmit={handleSubmit}
      onCancel={backToTransfer}
    />
  )
}
