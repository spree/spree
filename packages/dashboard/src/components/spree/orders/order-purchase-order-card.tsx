import type { Order, OrderUpdateParams } from '@spree/admin-sdk'
import {
  adminClient,
  downloadFromApi,
  EMPTY_FILE_UPLOAD_VALUE,
  FileUploadField,
  type FileUploadValue,
  getApiClient,
  signedIdParam,
  useAuth,
} from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardAction,
  CardContent,
  CardHeader,
  CardTitle,
  Input,
  toastManager,
} from '@spree/dashboard-ui'
import { DownloadIcon, FileTextIcon, PencilIcon } from '@spree/dashboard-ui/icons'
import { type FormEvent, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderMutation } from '../../../hooks/use-order'
import { PO_DOCUMENT_ACCEPT } from '../../../schemas/order'
import type { OnDemandCardProps } from './order-notes-cards'

/** Narrowed from the SDK's own contract so the payload cannot drift from it. */
type UpdateParams = Pick<OrderUpdateParams, 'po_number' | 'po_document_signed_id'>

/**
 * The buyer's own purchase-order reference and the document behind it.
 *
 * Editable after placement by design: correcting a reference the buyer forgot,
 * or attaching the PO they emailed after the fact, is a plain attribute write
 * rather than a change to what was sold, so it never goes through the
 * order-edit flow.
 */
export function OrderPurchaseOrderCard(props: { order: Order } & OnDemandCardProps) {
  return <PurchaseOrder {...props} as="card" />
}

/** The same, as a section of the customer card. */
export function OrderPurchaseOrderSection(props: { order: Order } & OnDemandCardProps) {
  return <PurchaseOrder {...props} as="section" />
}

/** Whether the buyer gave a purchase order for this order. */
export function hasPurchaseOrder(order: Order): boolean {
  return !!order.po_number || !!order.po_document_url
}

function PurchaseOrder({
  order,
  as,
  initialEditing = false,
  onOpen,
  onClose,
}: { order: Order; as: 'card' | 'section' } & OnDemandCardProps) {
  const { t } = useTranslation()
  const { token } = useAuth()
  const orderId = order.id

  const [editing, setEditing] = useState(initialEditing)
  const [document, setDocument] = useState<FileUploadValue>(EMPTY_FILE_UPLOAD_VALUE)
  // The signed id does not exist until the upload resolves, so saving during
  // one would silently drop the file.
  const [uploading, setUploading] = useState(false)

  const mutation = useOrderMutation(orderId, (params: UpdateParams) =>
    adminClient.orders.update(orderId, params),
  )

  function startEditing() {
    setEditing(true)
    onOpen?.()
  }

  // Refused while an upload is in flight: clearing the state here would not
  // stop it, and its onChange would land afterwards and restore the signed id
  // the merchant just discarded — attaching, on the next save, a document
  // they had cancelled.
  function stopEditing() {
    if (uploading) return

    setEditing(false)
    setDocument(EMPTY_FILE_UPLOAD_VALUE)
    onClose?.()
  }

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const data = new FormData(event.currentTarget)

    const params: UpdateParams = {
      po_number: data.get('po_number') as string,
      ...signedIdParam('po_document', document.signedId, document.cleared),
    }

    mutation.mutate(params, {
      onSuccess: stopEditing,
      onError: (error) =>
        toastManager.add({
          type: 'error',
          title: t('admin.orders.detail.purchase_order.save_failed'),
          description: error instanceof Error ? error.message : String(error),
        }),
    })
  }

  // Streamed through the admin endpoint rather than a public blob URL, so the
  // request has to carry the admin's credentials — and the tenant header the
  // SDK adds to every other request, or the download resolves against the
  // default store.
  async function handleDownload() {
    if (!order.po_document_url) return

    try {
      await downloadFromApi(
        token,
        order.po_document_url,
        order.po_document_filename ?? 'purchase-order',
        getApiClient().downloadHeaders?.() ?? {},
      )
    } catch (error) {
      // The fetch rejects on any non-success response, and a click handler
      // that swallows it leaves the merchant staring at a button that did
      // nothing.
      toastManager.add({
        type: 'error',
        title: t('admin.orders.detail.purchase_order.download_failed'),
        description: error instanceof Error ? error.message : String(error),
      })
    }
  }

  const title = t('admin.orders.detail.purchase_order.title')
  const editButton = (
    <Button
      type="button"
      variant="ghost"
      size="icon-sm"
      disabled={uploading}
      onClick={() => (editing ? stopEditing() : startEditing())}
      aria-label={`${t('admin.actions.edit')}: ${title}`}
    >
      <PencilIcon className="size-4" />
    </Button>
  )
  const content = (
    <>
      {editing ? (
        <form onSubmit={handleSubmit} className="flex flex-col gap-3">
          <Input
            name="po_number"
            // Opened from a button further down the page.
            autoFocus={initialEditing}
            defaultValue={order.po_number ?? ''}
            placeholder={t('admin.fields.order.po_number.placeholder')}
            aria-label={t('admin.fields.order.po_number.label')}
          />
          {/* Private storage: a purchase order carries the buyer's prices,
                terms and internal cost codes, and attaching a signed id never
                moves a blob between services. */}
          <FileUploadField
            private
            value={document}
            onChange={setDocument}
            accept={PO_DOCUMENT_ACCEPT}
            variant="file"
            icon={<FileTextIcon className="size-4" />}
            serverUrl={order.po_document_url}
            serverFilename={order.po_document_filename}
            label={t('admin.orders.detail.purchase_order.document')}
            help={t('admin.orders.detail.purchase_order.document_help')}
            onUploadingChange={setUploading}
          />
          <div className="flex justify-end gap-2">
            <Button
              type="button"
              variant="outline"
              size="sm"
              disabled={uploading}
              onClick={stopEditing}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" size="sm" disabled={mutation.isPending || uploading}>
              {mutation.isPending ? t('admin.actions.saving') : t('admin.actions.save')}
            </Button>
          </div>
        </form>
      ) : (
        <>
          {order.po_number ? (
            <p className="text-base tabular-nums">{order.po_number}</p>
          ) : (
            <p className="text-base text-muted-foreground">{t('admin.common.none')}</p>
          )}

          {order.po_document_url && (
            <Button variant="outline" size="sm" className="justify-start" onClick={handleDownload}>
              <DownloadIcon className="size-4 shrink-0" />
              <span className="truncate">
                {order.po_document_filename ?? t('admin.orders.detail.purchase_order.document')}
              </span>
            </Button>
          )}
        </>
      )}
    </>
  )

  if (as === 'section') {
    return (
      <section className="flex flex-col gap-1">
        <div className="flex items-center justify-between gap-2">
          <h3 className="font-medium text-base">{title}</h3>
          {editButton}
        </div>
        {content}
      </section>
    )
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>{title}</CardTitle>
        <CardAction>{editButton}</CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-3">{content}</CardContent>
    </Card>
  )
}
