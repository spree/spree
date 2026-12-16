import { zodResolver } from '@hookform/resolvers/zod'
import type { Invoice, InvoiceRequest, OrderDocument } from '@spree/admin-sdk'
import {
  type CurrencyCode,
  compareMoney,
  INVOICE_KINDS,
  type InvoiceKind,
  isDecimalString,
  isZeroMoney,
  normalizeMoneyInput,
} from '@spree/core'
import {
  Badge,
  Button,
  Card,
  CardContent,
  Collapsible,
  CollapsibleContent,
  CollapsibleTrigger,
  cn,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  FileDownload,
  hasExternalReferences,
  hasMetadata,
  Input,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
  Item,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  RowActions,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  StatusBadge,
  Switch,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BracesIcon,
  ChevronDownIcon,
  ChevronRightIcon,
  DownloadIcon,
  EyeIcon,
  EyeOffIcon,
  FileTextIcon,
  InboxIcon,
  PaperclipIcon,
  PlusIcon,
  SendIcon,
  UploadIcon,
} from '@spree/dashboard-ui/icons'
import { type ReactNode, useEffect, useState } from 'react'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod'
import type { PanelInvoiceCreateParams, PanelInvoiceGenerateParams } from '../api-client'
import { useDownload } from '../hooks/use-download'
import { useMoneyLocale } from '../hooks/use-money-locale'
import {
  canGenerateOrderInvoices,
  useCreateOrderDocument,
  useCreateOrderInvoice,
  useDeleteOrderDocument,
  useDeleteOrderInvoice,
  useGenerateOrderInvoice,
  useOrderDocuments,
  useOrderInvoiceRequests,
  useOrderInvoices,
  useResendOrderInvoice,
  useUpdateOrderDocument,
} from '../hooks/use-order-paperwork'
import { mapSpreeErrorsToForm } from '../lib/form-errors'
import { FileUploadField } from './file-upload-field'
import { InvoiceKindBadge, invoiceKindLabel } from './invoice-kind-badge'
import { Money } from './money'
import { useMetadataSheet } from './record-metadata'
import { StoreDatePicker } from './store-date-picker'

const AWAIT_SENT_FOR = 60_000

/** What each kind may point at: a credit note corrects a sale document, an invoice may replace a receipt. */
const ORIGINAL_KINDS: Partial<Record<InvoiceKind, InvoiceKind[]>> = {
  credit_note: ['invoice', 'receipt'],
  invoice: ['receipt'],
}

/**
 * An order's paperwork (docs/plans/6.1-invoices-and-receipts.md): its
 * invoices, receipts and credit notes, with any open request from the buyer,
 * above the other documents. Each is a section with one table, like the
 * order's fees and taxes. Shared by the admin and the seller panel, each
 * registering `orderPaperwork` on its API client.
 */
export function OrderDocumentsCard({
  orderId,
  currency,
  canEdit,
  canGenerate = true,
  invoicing = true,
  notice,
  customerEmail,
}: {
  orderId: string
  currency: CurrencyCode
  canEdit: boolean
  /** Where a sent invoice goes, named in the confirm. The seller panel cannot see it. */
  customerEmail?: string | null
  /**
   * False when someone else invoices the order: a seller who invoices their
   * own sales. Only read by a panel whose client can generate at all.
   */
  canGenerate?: boolean
  /**
   * False for an order that takes no invoices at all, such as one imported
   * from another platform: its Invoices section is left out.
   */
  invoicing?: boolean
  /** Shown at the top of the Invoices card, such as what invoicing still needs. */
  notice?: ReactNode
}) {
  const { t } = useTranslation()
  const [invoiceOpen, setInvoiceOpen] = useState(false)
  const [creditNoteOpen, setCreditNoteOpen] = useState(false)
  const [documentOpen, setDocumentOpen] = useState(false)
  // An invoice sent again is marked sent by the email job, which the list
  // watches for, up to a minute.
  const [awaitingSent, setAwaitingSent] = useState<string | null>(null)
  useEffect(() => {
    if (!awaitingSent) return
    const timer = setTimeout(() => setAwaitingSent(null), AWAIT_SENT_FOR)
    return () => clearTimeout(timer)
  }, [awaitingSent])
  const invoicesQuery = useOrderInvoices(orderId, awaitingSent)
  const createInvoice = useCreateOrderInvoice(orderId)
  const generateInvoice = useGenerateOrderInvoice(orderId)
  const invoices = invoicesQuery.data?.data ?? []
  const showGenerate = canEdit && canGenerate && canGenerateOrderInvoices()

  // An invoice or receipt needs nothing but the order; a credit note asks
  // for its amount first.
  function handleGenerate(kind: InvoiceKind) {
    if (kind === 'credit_note') setCreditNoteOpen(true)
    else generateInvoice.mutateAsync({ kind }).catch(() => undefined)
  }

  return (
    <>
      {invoicing && (
        <Section>
          <SectionHeader>
            <SectionTitle>
              <FileTextIcon className="size-4" />
              {t('admin.order_documents.invoices')}
            </SectionTitle>
            {canEdit && (
              <SectionActions className="flex-wrap justify-end">
                {showGenerate && (
                  <DropdownMenu>
                    <DropdownMenuTrigger asChild>
                      <Button size="sm" variant="outline" disabled={generateInvoice.isPending}>
                        <PlusIcon className="size-4" />
                        {t('admin.actions.generate')}
                        <ChevronDownIcon className="size-4" />
                      </Button>
                    </DropdownMenuTrigger>
                    <DropdownMenuContent align="end">
                      {INVOICE_KINDS.map((kind) => (
                        <DropdownMenuItem key={kind} onClick={() => handleGenerate(kind)}>
                          {invoiceKindLabel(kind)}
                        </DropdownMenuItem>
                      ))}
                    </DropdownMenuContent>
                  </DropdownMenu>
                )}
                <Button size="sm" variant="outline" onClick={() => setInvoiceOpen(true)}>
                  <UploadIcon className="size-4" />
                  {t('admin.order_documents.upload_invoice')}
                </Button>
              </SectionActions>
            )}
          </SectionHeader>
          <Card>
            {notice && (
              <CardContent role="status" className="border-b border-border-subtle text-base">
                {notice}
              </CardContent>
            )}
            <OpenInvoiceRequest orderId={orderId} />
            <InvoiceTable
              orderId={orderId}
              invoices={invoices}
              isLoading={invoicesQuery.isLoading}
              isError={invoicesQuery.isError}
              canEdit={canEdit}
              customerEmail={customerEmail}
              onResent={setAwaitingSent}
            />
          </Card>
        </Section>
      )}

      <Section>
        <SectionHeader>
          <SectionTitle>
            <PaperclipIcon className="size-4" />
            {t('admin.order_documents.title')}
          </SectionTitle>
          {canEdit && (
            <SectionActions>
              <Button size="sm" variant="outline" onClick={() => setDocumentOpen(true)}>
                <UploadIcon className="size-4" />
                {t('admin.order_documents.upload_document')}
              </Button>
            </SectionActions>
          )}
        </SectionHeader>
        <Card>
          <DocumentTable orderId={orderId} canEdit={canEdit} />
        </Card>
      </Section>

      {invoiceOpen && (
        <InvoiceUploadSheet
          currency={currency}
          invoices={invoices}
          onCreate={createInvoice.mutateAsync}
          onOpenChange={setInvoiceOpen}
        />
      )}
      {creditNoteOpen && (
        <CreditNoteDialog
          currency={currency}
          onGenerate={generateInvoice.mutateAsync}
          onOpenChange={setCreditNoteOpen}
        />
      )}
      {documentOpen && <DocumentUploadSheet orderId={orderId} onOpenChange={setDocumentOpen} />}
    </>
  )
}

function OpenInvoiceRequest({ orderId }: { orderId: string }) {
  const { t } = useTranslation()
  const { data, isError } = useOrderInvoiceRequests(orderId)
  // A failed load must not read as "the buyer asked for nothing".
  if (isError) {
    return (
      <CardContent
        role="alert"
        className="border-b border-border-subtle text-base text-destructive"
      >
        {t('admin.order_documents.request_load_failed')}
      </CardContent>
    )
  }
  const open = (data?.data ?? []).find((request: InvoiceRequest) => request.status === 'open')
  if (!open) return null

  const details = [open.company_name, open.tax_id].filter(Boolean).join(' · ')

  return (
    <Item
      role="status"
      className="flex-nowrap items-start gap-3 rounded-none border-0 border-b border-border-subtle px-3.5 py-3"
    >
      <ItemMedia className="mt-0.5">
        <InboxIcon className="size-4" />
      </ItemMedia>
      <ItemContent className="min-w-0">
        <ItemTitle>{t('admin.order_documents.request_open')}</ItemTitle>
        <ItemDescription>
          {details || t('admin.order_documents.request_no_details')}
        </ItemDescription>
      </ItemContent>
    </Item>
  )
}

/** Shown above rows a refresh failed to replace, so they are not taken as current. */
function StaleNotice() {
  const { t } = useTranslation()
  return (
    <CardContent role="alert" className="border-b border-border-subtle text-base text-destructive">
      {t('admin.errors.failed_to_load')}
    </CardContent>
  )
}

/** Loading, a failed load or nothing yet, in the card's body. */
function TableMessage({
  isLoading,
  isError,
  empty,
}: {
  isLoading: boolean
  isError: boolean
  empty: string
}) {
  const { t } = useTranslation()
  return (
    <CardContent>
      {isError ? (
        <p className="text-base text-destructive" role="alert">
          {t('admin.errors.failed_to_load')}
        </p>
      ) : (
        <p className="text-base text-muted-foreground">
          {isLoading ? t('admin.common.loading') : empty}
        </p>
      )}
    </CardContent>
  )
}

function InvoiceTable({
  orderId,
  invoices,
  isLoading,
  isError,
  canEdit,
  customerEmail,
  onResent,
}: {
  orderId: string
  invoices: Invoice[]
  isLoading: boolean
  isError: boolean
  canEdit: boolean
  customerEmail?: string | null
  onResent: (id: string) => void
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const download = useDownload()
  const resend = useResendOrderInvoice()
  const remove = useDeleteOrderInvoice(orderId)
  const metadataSheet = useMetadataSheet()

  async function handleSend(invoice: Invoice) {
    const ok = await confirm({
      title: customerEmail
        ? t('admin.order_documents.send_confirm.title', {
            number: invoice.number,
            email: customerEmail,
          })
        : t('admin.order_documents.send_confirm.title_to_customer', { number: invoice.number }),
      message: t('admin.order_documents.send_confirm.message'),
      confirmLabel: t('admin.actions.send'),
    })
    if (!ok) return
    await resend
      .mutateAsync(invoice.id)
      .then(() => onResent(invoice.id))
      .catch(() => undefined)
  }

  if (invoices.length === 0) {
    return (
      <TableMessage
        isLoading={isLoading}
        isError={isError}
        empty={t('admin.order_documents.no_invoices')}
      />
    )
  }

  async function handleDelete(invoice: Invoice) {
    const ok = await confirm({
      title: t('admin.order_documents.delete_invoice_title'),
      message: t('admin.order_documents.delete_invoice_message', { number: invoice.number }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (ok) await remove.mutateAsync(invoice.id).catch(() => undefined)
  }

  const numbers = new Map(invoices.map((invoice) => [invoice.id, invoice.number]))

  return (
    <>
      {isError && <StaleNotice />}
      <Table roundedTop={!isError}>
        <TableHeader>
          <TableRow>
            <TableHead>{t('admin.order_documents.fields.number')}</TableHead>
            <TableHead>{t('admin.order_documents.fields.kind')}</TableHead>
            <TableHead>{t('admin.order_documents.fields.issued_on')}</TableHead>
            <TableHead className="text-right">{t('admin.order_documents.fields.total')}</TableHead>
            <TableHead className="w-10" />
          </TableRow>
        </TableHeader>
        <TableBody>
          {invoices.map((invoice) => {
            const corrects = invoice.original_invoice_id && numbers.get(invoice.original_invoice_id)
            const details = [
              invoice.issuer_name,
              invoice.sent_at
                ? t('admin.order_documents.sent')
                : t('admin.order_documents.not_sent'),
              corrects && `${t('admin.order_documents.fields.original_invoice')} ${corrects}`,
            ].filter(Boolean)

            return (
              <TableRow key={invoice.id}>
                <TableCell>
                  <div className="flex min-w-0 flex-col items-start gap-1">
                    <FileDownload
                      filename={invoice.file_filename}
                      contentType={invoice.file_content_type}
                      byteSize={invoice.file_byte_size}
                      title={invoice.number}
                      downloadLabel={t('admin.order_documents.download_file', {
                        name: invoice.number,
                      })}
                      onDownload={() => download(invoice.download_url, invoice.file_filename)}
                    />
                    <span className="text-muted-foreground text-xs">{details.join(' · ')}</span>
                  </div>
                </TableCell>
                <TableCell>
                  <div className="flex flex-wrap items-center gap-1">
                    <InvoiceKindBadge kind={invoice.kind} />
                    {invoice.source === 'generated' && (
                      <Badge variant="outline">{t('admin.order_documents.generated')}</Badge>
                    )}
                  </div>
                </TableCell>
                <TableCell className="text-muted-foreground tabular-nums">
                  {invoice.issued_on}
                </TableCell>
                <TableCell className="text-right tabular-nums">
                  <Money amount={invoice.total} currency={invoice.currency} />
                </TableCell>
                <TableCell className="w-10 text-right">
                  <RowActions
                    actions={[
                      {
                        key: 'download',
                        label: t('admin.order_documents.download'),
                        icon: <DownloadIcon className="size-4" />,
                        visible: !!invoice.download_url,
                        onSelect: () => download(invoice.download_url, invoice.file_filename),
                      },
                      {
                        key: 'metadata',
                        label: t('admin.components.metadata_card.view'),
                        icon: <BracesIcon className="size-4" />,
                        // The seller panel's invoices carry no external references.
                        visible:
                          hasMetadata(invoice.metadata) ||
                          hasExternalReferences(invoice.external_references),
                        onSelect: () =>
                          metadataSheet.show(
                            invoice.metadata,
                            undefined,
                            invoice.external_references,
                          ),
                      },
                      {
                        key: 'resend',
                        label: invoice.sent_at
                          ? t('admin.order_documents.send_again')
                          : t('admin.actions.send'),
                        icon: <SendIcon className="size-4" />,
                        visible: canEdit && !!invoice.can_be_resent,
                        disabled: resend.isPending,
                        onSelect: () => handleSend(invoice),
                      },
                      {
                        key: 'delete',
                        visible: canEdit && !!invoice.can_be_deleted,
                        destructive: true,
                        onSelect: () => handleDelete(invoice),
                      },
                    ]}
                  />
                </TableCell>
              </TableRow>
            )
          })}
        </TableBody>
      </Table>
      {metadataSheet.sheet}
    </>
  )
}

function DocumentTable({ orderId, canEdit }: { orderId: string; canEdit: boolean }) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const download = useDownload()
  const { data, isLoading, isError } = useOrderDocuments(orderId)
  const update = useUpdateOrderDocument(orderId)
  const remove = useDeleteOrderDocument(orderId)
  const documents = data?.data ?? []

  if (documents.length === 0) {
    return (
      <TableMessage
        isLoading={isLoading}
        isError={isError}
        empty={t('admin.order_documents.no_documents')}
      />
    )
  }

  async function handleDelete(document: OrderDocument) {
    const ok = await confirm({
      title: t('admin.order_documents.delete_document_title'),
      message: t('admin.order_documents.delete_document_message', { label: document.label }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (ok) await remove.mutateAsync(document.id).catch(() => undefined)
  }

  return (
    <>
      {isError && <StaleNotice />}
      <Table roundedTop={!isError}>
        <TableHeader>
          <TableRow>
            <TableHead>{t('admin.order_documents.fields.label')}</TableHead>
            <TableHead>{t('admin.order_documents.visibility')}</TableHead>
            <TableHead className="w-10" />
          </TableRow>
        </TableHeader>
        <TableBody>
          {documents.map((document) => (
            <TableRow key={document.id}>
              <TableCell>
                <div className="flex min-w-0 flex-col items-start gap-1.5">
                  <span className="flex flex-wrap items-center gap-2">
                    {document.label}
                    {document.uploaded_by_customer && (
                      <Badge variant="outline">{t('admin.order_documents.from_customer')}</Badge>
                    )}
                  </span>
                  {document.file_filename && (
                    <FileDownload
                      filename={document.file_filename}
                      contentType={document.file_content_type}
                      byteSize={document.file_byte_size}
                      downloadLabel={t('admin.order_documents.download_file', {
                        name: document.file_filename,
                      })}
                      onDownload={() => download(document.download_url, document.file_filename)}
                    />
                  )}
                </div>
              </TableCell>
              <TableCell>
                {document.customer_visible ? (
                  <StatusBadge
                    status="visible"
                    tone="success"
                    label={t('admin.order_documents.visible')}
                  />
                ) : (
                  <StatusBadge
                    status="internal"
                    tone="neutral"
                    label={t('admin.order_documents.internal')}
                  />
                )}
              </TableCell>
              <TableCell className="w-10 text-right">
                <RowActions
                  actions={[
                    {
                      key: 'download',
                      label: t('admin.order_documents.download'),
                      icon: <DownloadIcon className="size-4" />,
                      visible: !!document.download_url,
                      onSelect: () => download(document.download_url, document.file_filename),
                    },
                    {
                      key: 'visibility',
                      label: document.customer_visible
                        ? t('admin.order_documents.hide_from_customer')
                        : t('admin.order_documents.show_to_customer'),
                      icon: document.customer_visible ? (
                        <EyeOffIcon className="size-4" />
                      ) : (
                        <EyeIcon className="size-4" />
                      ),
                      visible: canEdit && document.can_be_changed && !document.uploaded_by_customer,
                      disabled: update.isPending,
                      onSelect: () =>
                        update
                          .mutateAsync({
                            id: document.id,
                            params: { customer_visible: !document.customer_visible },
                          })
                          .catch(() => undefined),
                    },
                    {
                      key: 'delete',
                      // A seller changes only what their own team uploaded.
                      visible: canEdit && document.can_be_changed,
                      destructive: true,
                      onSelect: () => handleDelete(document),
                    },
                  ]}
                />
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </>
  )
}

// A blank optional field is left out of the request.
const optional = z
  .string()
  .trim()
  .transform((value) => value || null)

const AMOUNT_FIELDS = ['total', 'net_total', 'tax_total'] as const
type AmountField = (typeof AMOUNT_FIELDS)[number]

/** What the "More details" section holds, so it opens when one of them is refused. */
const DETAIL_FIELDS = ['issued_on', 'supplied_on', ...AMOUNT_FIELDS] as const

function invoiceFormSchema(
  t: (key: string) => string,
  { moneyLocale, totalRequired }: { moneyLocale: string; totalRequired: boolean },
) {
  // Typed in the reader's own number format, sent as a canonical decimal.
  const amount = z.string().transform((value) => normalizeMoneyInput(value, moneyLocale) || null)

  return z
    .object({
      kind: z.enum(INVOICE_KINDS),
      number: z
        .string()
        .trim()
        .min(1, { error: t('admin.order_documents.errors.number_required') }),
      issued_on: z.string().nullable(),
      supplied_on: z.string().nullable(),
      total: amount,
      net_total: amount,
      tax_total: amount,
      original_invoice_id: optional,
      file_signed_id: z.string().min(1, { error: t('admin.order_documents.errors.file_required') }),
    })
    .superRefine((values, ctx) => {
      for (const name of AMOUNT_FIELDS) {
        const value = values[name]
        if (value !== null && !isDecimalString(value)) {
          ctx.addIssue({
            code: 'custom',
            path: [name],
            message: t(
              name === 'total'
                ? 'admin.order_documents.errors.total_invalid'
                : 'admin.order_documents.errors.amount_invalid',
            ),
          })
        }
      }

      const { total } = values
      // The order says what an invoice or receipt comes to. Nothing says how
      // much a credit note corrects, or what a document with no order totals.
      if (total === null) {
        if (totalRequired || values.kind === 'credit_note') {
          ctx.addIssue({
            code: 'custom',
            path: ['total'],
            message: t('admin.order_documents.errors.total_invalid'),
          })
        }
        return
      }
      if (!isDecimalString(total) || isZeroMoney(total)) return

      const negative = compareMoney(total, '0') < 0
      if (values.kind === 'credit_note' ? !negative : negative) {
        ctx.addIssue({
          code: 'custom',
          path: ['total'],
          message: t(
            values.kind === 'credit_note'
              ? 'admin.order_documents.errors.credit_note_negative'
              : 'admin.order_documents.errors.total_not_negative',
          ),
        })
      }
    })
}

type InvoiceFormInput = z.input<ReturnType<typeof invoiceFormSchema>>
type InvoiceFormValues = z.output<ReturnType<typeof invoiceFormSchema>>

const INVOICE_DEFAULTS: InvoiceFormInput = {
  kind: 'invoice',
  number: '',
  issued_on: null,
  supplied_on: null,
  total: '',
  net_total: '',
  tax_total: '',
  original_invoice_id: '',
  file_signed_id: '',
}

/**
 * Records an invoice, receipt or credit note issued elsewhere. Saving is the
 * caller's, so the same form serves an order's invoices and a seller payout's
 * commission invoices.
 *
 * It asks for the file, the kind and the number. The dates and totals sit
 * under "More details", because the server fills them in: today as the issue
 * date, and the supply date and totals from the order.
 */
export function InvoiceUploadSheet({
  currency,
  invoices,
  totalRequired = false,
  onCreate,
  onOpenChange,
}: {
  currency: CurrencyCode
  /** Earlier documents: what a credit note corrects, or the receipt an invoice replaces. */
  invoices: Pick<Invoice, 'id' | 'number' | 'kind'>[]
  /**
   * Always ask for the total. For a document with no order to take it from:
   * a commission invoice on a seller payout.
   */
  totalRequired?: boolean
  onCreate: (params: PanelInvoiceCreateParams) => Promise<unknown>
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()
  const [detailsOpen, setDetailsOpen] = useState(false)
  const form = useForm<InvoiceFormInput, unknown, InvoiceFormValues>({
    resolver: zodResolver(invoiceFormSchema(t, { moneyLocale, totalRequired })),
    defaultValues: INVOICE_DEFAULTS,
  })
  const kind = form.watch('kind')
  const originalKinds = ORIGINAL_KINDS[kind] ?? []
  const correctable = invoices.filter((invoice) => originalKinds.includes(invoice.kind))
  const kindItems = INVOICE_KINDS.map((value) => ({
    value,
    label: invoiceKindLabel(value),
  }))
  const originalItems = correctable.map((invoice) => ({ value: invoice.id, label: invoice.number }))

  async function handleSubmit(values: InvoiceFormValues) {
    const { kind, number, file_signed_id, original_invoice_id, ...details } = values
    // A blank detail is left out, so the server fills it in.
    const filled = Object.fromEntries(
      Object.entries(details).filter((entry): entry is [string, string] => entry[1] !== null),
    )

    try {
      await onCreate({
        ...filled,
        kind,
        number,
        file_signed_id,
        // A credit note corrects an earlier document; an invoice may replace a receipt.
        // A choice made for another kind is dropped.
        ...(correctable.some((invoice) => invoice.id === original_invoice_id)
          ? { original_invoice_id }
          : {}),
      })
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  const { errors } = form.formState
  const totalUpFront = totalRequired || kind === 'credit_note'
  const detailsExpanded =
    detailsOpen || DETAIL_FIELDS.some((name) => errors[name] && !(name === 'total' && totalUpFront))

  const amountField = (name: AmountField) => (
    <Field key={name}>
      <FieldLabel htmlFor={`invoice-${name}`}>
        {t(`admin.order_documents.fields.${name}`)}
      </FieldLabel>
      <InputGroup>
        <InputGroupInput
          id={`invoice-${name}`}
          type="text"
          inputMode="decimal"
          aria-invalid={!!errors[name] || undefined}
          {...form.register(name)}
        />
        <InputGroupAddon align="inline-end">
          <InputGroupText>{currency}</InputGroupText>
        </InputGroupAddon>
      </InputGroup>
      {name === 'total' && (
        <FieldDescription>{t('admin.order_documents.fields.total_help')}</FieldDescription>
      )}
      <FieldError errors={[errors[name]]} />
    </Field>
  )

  return (
    <Sheet open onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.order_documents.upload_invoice')}</SheetTitle>
          <SheetDescription>
            {t('admin.order_documents.upload_invoice_description')}
          </SheetDescription>
        </SheetHeader>
        <form
          onSubmit={(event) => {
            form.handleSubmit(handleSubmit)(event)
            event.stopPropagation()
          }}
          className="flex min-h-0 flex-1 flex-col"
        >
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <FieldGroup>
              {errors.root?.message && (
                <p className="text-destructive text-base" role="alert">
                  {errors.root.message}
                </p>
              )}

              <Field>
                <FieldLabel>{t('admin.order_documents.fields.file')}</FieldLabel>
                <Controller
                  name="file_signed_id"
                  control={form.control}
                  render={({ field }) => (
                    <FileUploadField
                      value={{ signedId: field.value || null, previewUrl: null, cleared: false }}
                      onChange={(next) => field.onChange(next.signedId ?? '')}
                      accept="application/pdf"
                      private
                    />
                  )}
                />
                <FieldError errors={[errors.file_signed_id]} />
              </Field>

              <Field>
                <FieldLabel htmlFor="invoice-kind">
                  {t('admin.order_documents.fields.kind')}
                </FieldLabel>
                <Controller
                  name="kind"
                  control={form.control}
                  render={({ field }) => (
                    <Select
                      items={kindItems as never}
                      value={field.value}
                      onValueChange={field.onChange}
                    >
                      <SelectTrigger id="invoice-kind">
                        <SelectValue />
                      </SelectTrigger>
                      <SelectContent>
                        {kindItems.map((item) => (
                          <SelectItem key={item.value} value={item.value}>
                            {item.label}
                          </SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                  )}
                />
              </Field>

              <Field>
                <FieldLabel htmlFor="invoice-number">
                  {t('admin.order_documents.fields.number')}
                </FieldLabel>
                <Input
                  id="invoice-number"
                  aria-invalid={!!errors.number || undefined}
                  {...form.register('number')}
                />
                <FieldDescription>{t('admin.order_documents.fields.number_help')}</FieldDescription>
                <FieldError errors={[errors.number]} />
              </Field>

              {totalUpFront && amountField('total')}

              {originalItems.length > 0 && (
                <Field>
                  <FieldLabel htmlFor="invoice-original">
                    {kind === 'credit_note'
                      ? t('admin.order_documents.fields.original_invoice')
                      : t('admin.order_documents.fields.replaced_receipt')}
                  </FieldLabel>
                  <Controller
                    name="original_invoice_id"
                    control={form.control}
                    render={({ field }) => (
                      <Select
                        items={originalItems as never}
                        value={field.value}
                        onValueChange={field.onChange}
                      >
                        <SelectTrigger id="invoice-original">
                          <SelectValue placeholder={t('admin.common.select_placeholder')} />
                        </SelectTrigger>
                        <SelectContent>
                          {originalItems.map((item) => (
                            <SelectItem key={item.value} value={item.value}>
                              {item.label}
                            </SelectItem>
                          ))}
                        </SelectContent>
                      </Select>
                    )}
                  />
                </Field>
              )}

              <Collapsible open={detailsExpanded} onOpenChange={setDetailsOpen}>
                <CollapsibleTrigger className="flex items-center gap-1.5 font-medium text-base">
                  <ChevronRightIcon
                    className={cn(
                      'size-4 text-muted-foreground transition-transform duration-200 ease-out motion-reduce:transition-none',
                      detailsExpanded && 'rotate-90',
                    )}
                  />
                  {t('admin.order_documents.more_details')}
                </CollapsibleTrigger>
                {/* Not clipped: a date picker opens its calendar beneath itself. */}
                <CollapsibleContent className="overflow-visible">
                  <FieldGroup className="pt-4">
                    <p className="text-muted-foreground text-base">
                      {t(
                        totalRequired
                          ? 'admin.order_documents.more_details_help_no_order'
                          : 'admin.order_documents.more_details_help',
                      )}
                    </p>

                    <Field>
                      <FieldLabel htmlFor="invoice-issued-on">
                        {t('admin.order_documents.fields.issued_on')}
                      </FieldLabel>
                      <Controller
                        name="issued_on"
                        control={form.control}
                        render={({ field }) => (
                          <StoreDatePicker
                            id="invoice-issued-on"
                            inline
                            value={field.value}
                            onChange={field.onChange}
                          />
                        )}
                      />
                      <FieldError errors={[errors.issued_on]} />
                    </Field>

                    <Field>
                      <FieldLabel htmlFor="invoice-supplied-on">
                        {t('admin.order_documents.fields.supplied_on')}
                      </FieldLabel>
                      <Controller
                        name="supplied_on"
                        control={form.control}
                        render={({ field }) => (
                          <StoreDatePicker
                            id="invoice-supplied-on"
                            inline
                            value={field.value}
                            onChange={field.onChange}
                          />
                        )}
                      />
                      <FieldDescription>
                        {t('admin.order_documents.fields.supplied_on_help')}
                      </FieldDescription>
                      <FieldError errors={[errors.supplied_on]} />
                    </Field>

                    {AMOUNT_FIELDS.filter((name) => !(name === 'total' && totalUpFront)).map(
                      amountField,
                    )}
                  </FieldGroup>
                </CollapsibleContent>
              </Collapsible>
            </FieldGroup>
          </div>
          <SheetFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={form.formState.isSubmitting}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={form.formState.isSubmitting}>
              {t('admin.order_documents.upload')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

function creditNoteFormSchema(t: (key: string) => string, moneyLocale: string) {
  return z.object({
    amount: z
      .string()
      .transform((value) => normalizeMoneyInput(value, moneyLocale))
      .refine((value) => isDecimalString(value) && compareMoney(value, '0') > 0, {
        error: t('admin.order_documents.errors.amount_positive'),
      }),
  })
}

type CreditNoteFormValues = z.infer<ReturnType<typeof creditNoteFormSchema>>

/** Asks how much a generated credit note credits; the order says the rest. */
function CreditNoteDialog({
  currency,
  onGenerate,
  onOpenChange,
}: {
  currency: CurrencyCode
  onGenerate: (params: PanelInvoiceGenerateParams) => Promise<unknown>
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()
  const form = useForm<CreditNoteFormValues>({
    resolver: zodResolver(creditNoteFormSchema(t, moneyLocale)),
    defaultValues: { amount: '' },
  })

  async function handleSubmit({ amount }: CreditNoteFormValues) {
    try {
      await onGenerate({ kind: 'credit_note', amount })
      onOpenChange(false)
    } catch {
      // The mutation has already said why; the dialog stays open to try again.
    }
  }

  const { errors } = form.formState

  return (
    <Dialog open onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.order_documents.credit_note_title')}</DialogTitle>
          <DialogDescription>
            {t('admin.order_documents.credit_note_description')}
          </DialogDescription>
        </DialogHeader>
        <form
          onSubmit={(event) => {
            form.handleSubmit(handleSubmit)(event)
            event.stopPropagation()
          }}
        >
          <DialogBody>
            <Field>
              <FieldLabel htmlFor="credit-note-amount">
                {t('admin.order_documents.fields.amount')}
              </FieldLabel>
              <InputGroup>
                <InputGroupInput
                  id="credit-note-amount"
                  type="text"
                  inputMode="decimal"
                  autoFocus
                  aria-invalid={!!errors.amount || undefined}
                  {...form.register('amount')}
                />
                <InputGroupAddon align="inline-end">
                  <InputGroupText>{currency}</InputGroupText>
                </InputGroupAddon>
              </InputGroup>
              <FieldDescription>{t('admin.order_documents.fields.amount_help')}</FieldDescription>
              <FieldError errors={[errors.amount]} />
            </Field>
          </DialogBody>
          <DialogFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={form.formState.isSubmitting}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={form.formState.isSubmitting}>
              {t('admin.actions.generate')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}

function documentFormSchema(t: (key: string) => string) {
  return z.object({
    label: z
      .string()
      .trim()
      .min(1, { error: t('admin.order_documents.errors.label_required') }),
    customer_visible: z.boolean(),
    file_signed_id: z.string().min(1, { error: t('admin.order_documents.errors.file_required') }),
  })
}

type DocumentFormValues = z.infer<ReturnType<typeof documentFormSchema>>

function DocumentUploadSheet({
  orderId,
  onOpenChange,
}: {
  orderId: string
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const create = useCreateOrderDocument(orderId)
  const form = useForm<DocumentFormValues>({
    resolver: zodResolver(documentFormSchema(t)),
    defaultValues: { label: '', customer_visible: false, file_signed_id: '' },
  })

  async function handleSubmit(values: DocumentFormValues) {
    try {
      await create.mutateAsync(values)
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  const { errors } = form.formState

  return (
    <Sheet open onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.order_documents.upload_document')}</SheetTitle>
          <SheetDescription>
            {t('admin.order_documents.upload_document_description')}
          </SheetDescription>
        </SheetHeader>
        <form
          onSubmit={(event) => {
            form.handleSubmit(handleSubmit)(event)
            event.stopPropagation()
          }}
          className="flex min-h-0 flex-1 flex-col"
        >
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <FieldGroup>
              {errors.root?.message && (
                <p className="text-destructive text-base" role="alert">
                  {errors.root.message}
                </p>
              )}
              <Field>
                <FieldLabel htmlFor="document-label">
                  {t('admin.order_documents.fields.label')}
                </FieldLabel>
                <Input
                  id="document-label"
                  aria-invalid={!!errors.label || undefined}
                  {...form.register('label')}
                />
                <FieldError errors={[errors.label]} />
              </Field>
              <Field>
                <FieldLabel>{t('admin.order_documents.fields.file')}</FieldLabel>
                <Controller
                  name="file_signed_id"
                  control={form.control}
                  render={({ field }) => (
                    <FileUploadField
                      value={{ signedId: field.value || null, previewUrl: null, cleared: false }}
                      onChange={(next) => field.onChange(next.signedId ?? '')}
                      accept="application/pdf,image/*,.doc,.docx,.xls,.xlsx,.ods,.csv"
                      private
                    />
                  )}
                />
                <FieldError errors={[errors.file_signed_id]} />
              </Field>
              <Field orientation="horizontal">
                <Controller
                  name="customer_visible"
                  control={form.control}
                  render={({ field }) => (
                    <Switch
                      id="document-visible"
                      checked={field.value}
                      onCheckedChange={field.onChange}
                    />
                  )}
                />
                <FieldLabel htmlFor="document-visible">
                  {t('admin.order_documents.fields.customer_visible')}
                </FieldLabel>
              </Field>
              <FieldDescription>
                {t('admin.order_documents.fields.customer_visible_help')}
              </FieldDescription>
            </FieldGroup>
          </div>
          <SheetFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={form.formState.isSubmitting}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={form.formState.isSubmitting}>
              {t('admin.order_documents.upload')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}
