import { INVOICE_KINDS } from '@spree/core'
import {
  defineTable,
  formatMoney,
  InvoiceKindBadge,
  invoiceKindLabel,
  useDownload,
  useTenantId,
} from '@spree/dashboard-core'
import { Button, RelativeTime } from '@spree/dashboard-ui'
import { ReceiptTextIcon } from '@spree/dashboard-ui/icons'
import type { Invoice } from '@spree/seller-sdk'
import { Link } from '@tanstack/react-router'
import i18n from 'i18next'

/** The invoice number, downloading the PDF through the Seller API. */
function InvoiceNumber({ invoice }: { invoice: Invoice }) {
  const download = useDownload()

  return (
    <Button
      type="button"
      variant="ghost"
      size="sm"
      className="-ml-2 font-medium"
      onClick={() => download(invoice.download_url, invoice.file_filename ?? invoice.number)}
    >
      {invoice.number}
    </Button>
  )
}

/** The order the invoice is for, which a commission invoice has none of. */
function OrderCell({ invoice }: { invoice: Invoice }) {
  const sellerId = useTenantId()

  if (!invoice.order_id) return <>—</>

  return (
    <Link
      to="/$sellerId/orders/$orderId"
      params={{ sellerId, orderId: invoice.order_id }}
      className="text-foreground no-underline"
    >
      {invoice.order_number}
    </Link>
  )
}

defineTable<Invoice>('seller-invoices', {
  title: i18n.t('invoices.title'),
  description: i18n.t('invoices.subtitle'),
  docsPath: 'sellers/seller-panel#invoices',
  searchParam: 'number_cont',
  searchPlaceholder: i18n.t('invoices.search_placeholder'),
  defaultSort: { field: 'issued_on', direction: 'desc' },
  emptyIcon: <ReceiptTextIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('invoices.empty'),
  columns: [
    {
      key: 'number',
      label: i18n.t('invoices.columns.number'),
      sortable: true,
      default: true,
      render: (invoice) => <InvoiceNumber invoice={invoice} />,
    },
    {
      key: 'kind',
      label: i18n.t('invoices.columns.kind'),
      sortable: true,
      filterable: true,
      filterType: 'enum',
      filterOptions: INVOICE_KINDS.map((value) => ({ value, label: invoiceKindLabel(value) })),
      quickFilter: true,
      default: true,
      render: (invoice) => <InvoiceKindBadge kind={invoice.kind} />,
    },
    {
      key: 'order',
      label: i18n.t('orders.columns.number'),
      default: true,
      render: (invoice) => <OrderCell invoice={invoice} />,
    },
    {
      key: 'issuer_name',
      label: i18n.t('invoices.columns.issuer'),
      default: true,
      render: (invoice) =>
        invoice.seller_payout_id ? i18n.t('invoices.commission') : (invoice.issuer_name ?? '—'),
    },
    {
      key: 'total',
      label: i18n.t('invoices.columns.total'),
      sortable: true,
      default: true,
      render: (invoice) => formatMoney(invoice.total, invoice.currency, i18n.language),
    },
    {
      key: 'issued_on',
      label: i18n.t('invoices.columns.issued_on'),
      sortable: true,
      filterable: true,
      filterType: 'date',
      default: true,
      render: (invoice) => invoice.issued_on,
    },
    {
      key: 'sent_at',
      label: i18n.t('invoices.columns.sent_at'),
      sortable: true,
      default: true,
      render: (invoice) =>
        invoice.sent_at ? (
          <RelativeTime iso={invoice.sent_at} />
        ) : (
          i18n.t('admin.order_documents.not_sent')
        ),
    },
  ],
})
