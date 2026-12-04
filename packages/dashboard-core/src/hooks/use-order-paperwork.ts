import type { Invoice, OrderDocument } from '@spree/admin-sdk'
import { useQuery } from '@tanstack/react-query'
import {
  getApiClient,
  type PanelInvoiceCreateParams,
  type PanelInvoiceGenerateParams,
  type PanelOrderDocumentCreateParams,
} from '../api-client'
import { i18n } from '../lib/i18n'
import { useResourceKey } from '../lib/query-keys'
import { listEveryPage } from '../lib/store-config'
import { useResourceMutation } from './use-resource-mutation'

/**
 * The registered panel's order paperwork resource. Throws rather than
 * answering undefined: the Documents card is the only caller, and a panel
 * that renders it without registering the resource is misconfigured.
 */
function resource() {
  const paperwork = getApiClient().orderPaperwork
  if (!paperwork) {
    throw new Error(
      '@spree/dashboard-core: this panel registered no `orderPaperwork` resource, so the ' +
        'order Documents card cannot load. Add one in setApiClient(), or drop the card.',
    )
  }
  return paperwork
}

const PAGE_SIZE = 100

/**
 * Every invoice on the order, read page by page: the card lists them all and
 * any one of them can be the original a credit note corrects. While
 * `awaitingSent` names an invoice just sent again and not yet marked sent,
 * the list is read again every few seconds: the email job marks it.
 */
export function useOrderInvoices(orderId: string, awaitingSent?: string | null) {
  return useQuery({
    queryKey: useResourceKey('order-invoices', orderId),
    queryFn: () =>
      listEveryPage((page) => resource().invoices.list(orderId, { page, limit: PAGE_SIZE })),
    refetchInterval: (query) => {
      if (!awaitingSent) return false
      const invoice = query.state.data?.data.find((candidate) => candidate.id === awaitingSent)
      return invoice && !invoice.sent_at ? SENT_POLL_INTERVAL : false
    },
  })
}

const SENT_POLL_INTERVAL = 3_000

export function useOrderInvoiceRequests(orderId: string) {
  return useQuery({
    queryKey: useResourceKey('order-invoice-requests', orderId),
    queryFn: () => resource().invoiceRequests.list(orderId),
  })
}

/** Every document on the order, read page by page. */
export function useOrderDocuments(orderId: string) {
  return useQuery({
    queryKey: useResourceKey('order-documents', orderId),
    queryFn: () =>
      listEveryPage((page) => resource().documents.list(orderId, { page, limit: PAGE_SIZE })),
  })
}

// Uploading an invoice can fulfil the buyer's request, so both lists refresh,
// with the panel's invoices list and the admin's count of orders missing one.
const invoiceKeys = (orderId: string) => [
  ['order-invoices', orderId],
  ['order-invoice-requests', orderId],
  ['invoices'],
  ['orders', 'missing-invoices'],
]

export function useCreateOrderInvoice(orderId: string) {
  return useResourceMutation<Invoice, Error, PanelInvoiceCreateParams>({
    mutationFn: (params) => resource().invoices.create(orderId, params),
    invalidate: invoiceKeys(orderId),
    successMessage: i18n.t('admin.order_documents.invoice_uploaded'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
  })
}

/** Whether this panel can have Spree issue invoices. The admin can; a seller's panel cannot. */
export function canGenerateOrderInvoices(): boolean {
  return !!getApiClient().orderPaperwork?.invoices.generate
}

export function useGenerateOrderInvoice(orderId: string) {
  return useResourceMutation<Invoice, Error, PanelInvoiceGenerateParams>({
    mutationFn: (params) => {
      const generate = resource().invoices.generate
      if (!generate) throw new Error('@spree/dashboard-core: this panel cannot generate invoices.')
      return generate(orderId, params)
    },
    invalidate: invoiceKeys(orderId),
    successMessage: i18n.t('admin.order_documents.document_generated'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
    // Invoice and Receipt are issued straight from a menu, with no form to
    // show a refusal in.
    showValidationErrors: true,
  })
}

export function useDeleteOrderInvoice(orderId: string) {
  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => resource().invoices.delete(id),
    invalidate: invoiceKeys(orderId),
    successMessage: i18n.t('admin.common.deleted'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
  })
}

export function useResendOrderInvoice() {
  return useResourceMutation<Invoice, Error, string>({
    // Sending happens later in a job: the invoices list watches for it.
    mutationFn: (id) => resource().invoices.resend(id),
    successMessage: i18n.t('admin.order_documents.invoice_resent'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

export function useCreateOrderDocument(orderId: string) {
  return useResourceMutation<OrderDocument, Error, PanelOrderDocumentCreateParams>({
    mutationFn: (params) => resource().documents.create(orderId, params),
    invalidate: [['order-documents', orderId]],
    successMessage: i18n.t('admin.order_documents.document_uploaded'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
  })
}

export function useUpdateOrderDocument(orderId: string) {
  return useResourceMutation<
    OrderDocument,
    Error,
    { id: string; params: { label?: string; customer_visible?: boolean } }
  >({
    mutationFn: ({ id, params }) => resource().documents.update(orderId, id, params),
    invalidate: [['order-documents', orderId]],
    successMessage: i18n.t('admin.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

export function useDeleteOrderDocument(orderId: string) {
  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => resource().documents.delete(orderId, id),
    invalidate: [['order-documents', orderId]],
    successMessage: i18n.t('admin.common.deleted'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
  })
}
