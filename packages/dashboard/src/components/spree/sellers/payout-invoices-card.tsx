import type { SellerPayout } from '@spree/admin-sdk'
import { InvoiceKindBadge, InvoiceUploadSheet, Money, useDownload } from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardAction,
  CardHeader,
  CardTitle,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from '@spree/dashboard-ui'
import { UploadIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useCreatePayoutInvoice, usePayoutInvoices } from '../../../hooks/use-invoices'

/**
 * The marketplace's commission invoices to the seller for this payout,
 * uploaded from the operator's accounting system. The seller sees them in
 * their panel.
 */
export function PayoutInvoicesCard({
  payout,
  canEdit,
}: {
  payout: SellerPayout
  canEdit: boolean
}) {
  const { t } = useTranslation()
  const download = useDownload()
  const [uploading, setUploading] = useState(false)
  const { data, isLoading, isError } = usePayoutInvoices(payout.id)
  const create = useCreatePayoutInvoice(payout.id)
  const invoices = data?.data ?? []

  return (
    <Card>
      <CardHeader>
        <CardTitle>
          {t('admin.payouts.invoices.title')}
          {invoices.length > 0 && <Badge variant="outline">{invoices.length}</Badge>}
        </CardTitle>
        {canEdit && (
          <CardAction>
            <Button size="sm" variant="outline" onClick={() => setUploading(true)}>
              <UploadIcon className="size-4" />
              {t('admin.order_documents.upload_invoice')}
            </Button>
          </CardAction>
        )}
      </CardHeader>

      {isError && (
        <p className="px-6 pb-6 text-base text-destructive" role="alert">
          {t('admin.errors.failed_to_load')}
        </p>
      )}
      {isLoading ? (
        <p className="px-6 pb-6 text-base text-muted-foreground">{t('admin.common.loading')}</p>
      ) : invoices.length === 0 ? (
        !isError && (
          <p className="px-6 pb-6 text-base text-muted-foreground">
            {t('admin.payouts.invoices.empty')}
          </p>
        )
      ) : (
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>{t('admin.invoices.number')}</TableHead>
              <TableHead>{t('admin.invoices.kind')}</TableHead>
              <TableHead>{t('admin.invoices.issued_on')}</TableHead>
              <TableHead className="text-right">{t('admin.invoices.total')}</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {invoices.map((invoice) => (
              <TableRow key={invoice.id}>
                <TableCell>
                  <Button
                    type="button"
                    variant="ghost"
                    size="sm"
                    className="-ml-2"
                    onClick={() =>
                      download(invoice.download_url, invoice.file_filename ?? invoice.number)
                    }
                  >
                    {invoice.number}
                  </Button>
                </TableCell>
                <TableCell>
                  <InvoiceKindBadge kind={invoice.kind} />
                </TableCell>
                <TableCell className="text-muted-foreground tabular-nums">
                  {invoice.issued_on}
                </TableCell>
                <TableCell className="text-right tabular-nums">
                  <Money amount={invoice.total} currency={invoice.currency} />
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}

      {uploading && (
        <InvoiceUploadSheet
          currency={payout.currency}
          invoices={invoices}
          // A payout has no order for the server to take the total from.
          totalRequired
          onCreate={create.mutateAsync}
          onOpenChange={setUploading}
        />
      )}
    </Card>
  )
}
