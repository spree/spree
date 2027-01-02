import { zodResolver } from '@hookform/resolvers/zod'
import type { TaxExemptionCertificate } from '@spree/admin-sdk'
import {
  CountryCombobox,
  downloadFromApi,
  FileUploadField,
  formatFileSize,
  mapSpreeErrorsToForm,
  StateCombobox,
  StoreDatePicker,
  useAuth,
  useCountryStates,
  useStore,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardContent,
  Combobox,
  ComboboxContent,
  ComboboxEmpty,
  ComboboxInput,
  ComboboxItem,
  ComboboxList,
  Empty,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  RowActions,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  StatusBadge,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BadgeCheckIcon,
  BanIcon,
  DownloadIcon,
  PaperclipIcon,
  PlusIcon,
  ShieldCheckIcon,
} from '@spree/dashboard-ui/icons'
import { parseISO } from 'date-fns'
import { formatInTimeZone } from 'date-fns-tz'
import { useEffect, useMemo, useState } from 'react'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import {
  useCreateTaxExemptionCertificate,
  useDeleteTaxExemptionCertificate,
  useRevokeTaxExemptionCertificate,
  useTaxExemptionCertificates,
  useVerifyTaxExemptionCertificate,
} from '../../hooks/use-companies'
import { useTaxExemptionReasons } from '../../hooks/use-reasons'
import {
  TAX_EXEMPTION_CERTIFICATE_DEFAULTS,
  type TaxExemptionCertificateFormValues,
  taxExemptionCertificateFormSchema,
  taxExemptionCertificateValuesToParams,
} from '../../schemas/company'
import { JurisdictionLabel } from './jurisdiction-label'

/**
 * Certificate dates are days, not moments — render them in the store's
 * timezone without a time part so an expiry never reads as the day before.
 */
function StoreDate({ iso }: { iso: string }) {
  const { timezone } = useStore()
  return <>{formatInTimeZone(parseISO(iso), timezone, 'PP')}</>
}

function isToReview(certificate: TaxExemptionCertificate) {
  return certificate.submitted_by_customer && certificate.status === 'pending'
}

/** One selectable exemption reason. */
interface ReasonOption {
  value: string
  label: string
}

/**
 * Evidence that this business's purchases are not taxed. Accepting or
 * withdrawing one is a decision rather than an edit, so each is its own action
 * — and a certificate that has been acted on is revoked, never deleted.
 */
export function TaxExemptionCertificatesCard({
  companyId,
  canEdit,
}: {
  companyId: string
  canEdit: boolean
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { token } = useAuth()
  const { data, isLoading } = useTaxExemptionCertificates(companyId)
  const verifyMutation = useVerifyTaxExemptionCertificate(companyId)
  const revokeMutation = useRevokeTaxExemptionCertificate(companyId)
  const deleteMutation = useDeleteTaxExemptionCertificate(companyId)
  const [addOpen, setAddOpen] = useState(false)

  // Those the customer sent and nobody decided on come first, then the newest.
  const certificates = useMemo(
    () =>
      [...(data?.data ?? [])].sort(
        (a, b) =>
          Number(isToReview(b)) - Number(isToReview(a)) || b.created_at.localeCompare(a.created_at),
      ),
    [data],
  )
  const toReview = certificates.filter(isToReview).length

  async function handleRevoke(certificate: TaxExemptionCertificate) {
    const ok = await confirm({
      title: t('admin.tax_exemption_certificates.revoke_confirm.title'),
      message: t('admin.tax_exemption_certificates.revoke_confirm.message', {
        number: certificate.certificate_number,
      }),
      variant: 'destructive',
      confirmLabel: t('admin.tax_exemption_certificates.revoke_action'),
    })
    if (!ok) return
    await revokeMutation.mutateAsync(certificate.id).catch(() => undefined)
  }

  async function handleDelete(certificate: TaxExemptionCertificate) {
    const ok = await confirm({
      title: t('admin.tax_exemption_certificates.delete_confirm.title'),
      message: t('admin.tax_exemption_certificates.delete_confirm.message', {
        number: certificate.certificate_number,
      }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(certificate.id).catch(() => undefined)
  }

  async function handleDownload(certificate: TaxExemptionCertificate) {
    if (!certificate.document_url) return
    // Streamed through the admin endpoint rather than a public blob URL, so
    // the request has to carry the admin's credentials.
    await downloadFromApi(
      token,
      certificate.document_url,
      certificate.document_filename ?? 'certificate',
    )
  }

  return (
    <Section>
      <SectionHeader>
        <SectionTitle>
          <ShieldCheckIcon />
          {t('admin.tax_exemption_certificates.title')}
          {certificates.length > 0 && <Badge variant="outline">{certificates.length}</Badge>}
          {toReview > 0 && (
            <StatusBadge
              status="pending"
              label={t('admin.tax_exemption_certificates.to_review_count', { count: toReview })}
            />
          )}
        </SectionTitle>
        {canEdit && (
          <SectionActions>
            <Button size="sm" variant="outline" onClick={() => setAddOpen(true)}>
              <PlusIcon className="size-4" />
              {t('admin.tax_exemption_certificates.add_cta')}
            </Button>
          </SectionActions>
        )}
      </SectionHeader>

      <Card>
        {isLoading || certificates.length === 0 ? (
          <CardContent>
            {isLoading ? (
              <p className="text-muted-foreground text-base">{t('admin.common.loading')}</p>
            ) : (
              <Empty className="p-4">
                <EmptyHeader>
                  <EmptyMedia variant="icon">
                    <ShieldCheckIcon />
                  </EmptyMedia>
                  <EmptyTitle>{t('admin.tax_exemption_certificates.empty')}</EmptyTitle>
                </EmptyHeader>
              </Empty>
            )}
          </CardContent>
        ) : (
          <Table roundedTop scrollX>
            <TableHeader>
              <TableRow>
                <TableHead>{t('admin.tax_exemption_certificates.columns.certificate')}</TableHead>
                <TableHead>{t('admin.fields.expires_at.label')}</TableHead>
                <TableHead>{t('admin.tax_exemption_certificates.columns.document')}</TableHead>
                <TableHead className="w-10" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {certificates.map((certificate) => (
                <TableRow key={certificate.id}>
                  <TableCell>
                    <div className="flex flex-wrap items-center gap-2 font-medium text-base">
                      {certificate.certificate_number}
                      <StatusBadge
                        status={certificate.status}
                        label={t(`admin.tax_exemption_certificates.status.${certificate.status}`, {
                          defaultValue: certificate.status,
                        })}
                      />
                      {certificate.lapsed && certificate.status !== 'expired' && (
                        <StatusBadge
                          status="expired"
                          label={t('admin.tax_exemption_certificates.lapsed')}
                        />
                      )}
                    </div>
                    <div className="text-muted-foreground text-xs">
                      {certificate.tax_exemption_reason?.name ?? '—'}
                      {' · '}
                      <JurisdictionLabel
                        countryCode={certificate.country_code}
                        stateCode={certificate.state_code}
                      />
                      {certificate.issuing_authority && ` · ${certificate.issuing_authority}`}
                      {certificate.submitted_by_customer &&
                        ` · ${t('admin.tax_exemption_certificates.sent_by_customer')}`}
                    </div>
                  </TableCell>
                  <TableCell className="whitespace-nowrap text-muted-foreground">
                    {certificate.expires_at ? (
                      <StoreDate iso={certificate.expires_at} />
                    ) : (
                      t('admin.tax_exemption_certificates.never_expires')
                    )}
                  </TableCell>
                  <TableCell>
                    {certificate.document_filename ? (
                      <Button
                        type="button"
                        variant="ghost"
                        size="sm"
                        className="-ml-2 max-w-56 justify-start text-xs"
                        onClick={() => handleDownload(certificate)}
                      >
                        <PaperclipIcon className="size-3" />
                        <span className="truncate">{certificate.document_filename}</span>
                        {certificate.document_byte_size ? (
                          <span className="text-muted-foreground">
                            ({formatFileSize(certificate.document_byte_size)})
                          </span>
                        ) : null}
                      </Button>
                    ) : (
                      <span className="text-muted-foreground text-xs">
                        {t('admin.tax_exemption_certificates.no_document')}
                      </span>
                    )}
                  </TableCell>
                  <TableCell className="w-10 text-right">
                    <RowActions
                      actions={[
                        {
                          key: 'download',
                          label: t('admin.tax_exemption_certificates.download_action'),
                          icon: <DownloadIcon className="size-4" />,
                          visible: !!certificate.document_url,
                          onSelect: () => handleDownload(certificate),
                        },
                        {
                          key: 'verify',
                          label: t('admin.tax_exemption_certificates.verify_action'),
                          icon: <BadgeCheckIcon className="size-4" />,
                          visible: canEdit && certificate.status === 'pending',
                          disabled: verifyMutation.isPending,
                          onSelect: () =>
                            verifyMutation.mutateAsync(certificate.id).catch(() => undefined),
                        },
                        {
                          key: 'revoke',
                          label: t('admin.tax_exemption_certificates.revoke_action'),
                          icon: <BanIcon className="size-4" />,
                          visible: canEdit && certificate.status !== 'revoked',
                          disabled: revokeMutation.isPending,
                          destructive: true,
                          onSelect: () => handleRevoke(certificate),
                        },
                        {
                          key: 'delete',
                          visible: canEdit && !!certificate.can_be_deleted,
                          destructive: true,
                          onSelect: () => handleDelete(certificate),
                        },
                      ]}
                    />
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </Card>

      {addOpen && <CertificateSheet companyId={companyId} open onOpenChange={setAddOpen} />}
    </Section>
  )
}

function CertificateSheet({
  companyId,
  open,
  onOpenChange,
}: {
  companyId: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const createMutation = useCreateTaxExemptionCertificate(companyId)
  const reasons = useTaxExemptionReasons()
  // Only the reasons the store still offers; the server refuses any other.
  const reasonOptions: ReasonOption[] = useMemo(
    () =>
      reasons
        .filter((reason) => reason.active)
        .map((reason) => ({ value: reason.id, label: reason.name })),
    [reasons],
  )
  const form = useForm<TaxExemptionCertificateFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(taxExemptionCertificateFormSchema) as any,
    defaultValues: TAX_EXEMPTION_CERTIFICATE_DEFAULTS,
  })

  useEffect(() => {
    if (open) form.reset(TAX_EXEMPTION_CERTIFICATE_DEFAULTS)
  }, [open, form])

  const countryCode = form.watch('country_code')
  const { states } = useCountryStates(countryCode || null)

  async function handleSubmit(values: TaxExemptionCertificateFormValues) {
    try {
      await createMutation.mutateAsync(taxExemptionCertificateValuesToParams(values))
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  const { errors } = form.formState

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.tax_exemption_certificates.add_title')}</SheetTitle>
          <SheetDescription>
            {t('admin.tax_exemption_certificates.dialog_description')}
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
                <FieldLabel htmlFor="certificate_number">
                  {t('admin.fields.certificate_number.label')}
                </FieldLabel>
                <Input
                  id="certificate_number"
                  autoFocus
                  aria-invalid={!!errors.certificate_number || undefined}
                  {...form.register('certificate_number')}
                />
                <FieldError errors={[errors.certificate_number]} />
              </Field>

              <Field>
                <FieldLabel htmlFor="tax_exemption_reason_id">
                  {t('admin.fields.tax_exemption_reason_id.label')}
                </FieldLabel>
                <Controller
                  name="tax_exemption_reason_id"
                  control={form.control}
                  render={({ field }) => {
                    const selected = reasonOptions.find((o) => o.value === field.value) ?? null
                    return (
                      <Combobox
                        items={reasonOptions}
                        value={selected}
                        onValueChange={(option: ReasonOption | null) =>
                          field.onChange(option?.value ?? '')
                        }
                        itemToStringLabel={(option: ReasonOption | null) => option?.label ?? ''}
                        itemToStringValue={(option: ReasonOption | null) => option?.value ?? ''}
                      >
                        <ComboboxInput
                          id="tax_exemption_reason_id"
                          placeholder={t('admin.tax_exemption_certificates.select_reason')}
                        />
                        <ComboboxContent>
                          <ComboboxEmpty>
                            {reasonOptions.length
                              ? t('admin.common.no_results')
                              : t('admin.tax_exemption_certificates.no_reasons')}
                          </ComboboxEmpty>
                          <ComboboxList>
                            {(option: ReasonOption) => (
                              <ComboboxItem key={option.value} value={option}>
                                {option.label}
                              </ComboboxItem>
                            )}
                          </ComboboxList>
                        </ComboboxContent>
                      </Combobox>
                    )
                  }}
                />
                <FieldDescription>
                  {t('admin.fields.tax_exemption_reason_id.help')}
                </FieldDescription>
                <FieldError errors={[errors.tax_exemption_reason_id]} />
              </Field>

              <Field>
                <FieldLabel htmlFor="certificate-country">
                  {t('admin.fields.country.label')}
                </FieldLabel>
                <Controller
                  name="country_code"
                  control={form.control}
                  render={({ field }) => (
                    <CountryCombobox
                      value={field.value}
                      onValueChange={(iso) => {
                        field.onChange(iso)
                        form.setValue('state_code', '', { shouldDirty: true })
                      }}
                      placeholder={t('admin.jurisdiction.everywhere')}
                    />
                  )}
                />
                <FieldDescription>
                  {t('admin.fields.tax_exemption_certificate.country_code.help')}
                </FieldDescription>
              </Field>

              {countryCode && states.length > 0 && (
                <Field>
                  <FieldLabel htmlFor="certificate-state">
                    {t('admin.fields.state.label')}
                  </FieldLabel>
                  <Controller
                    name="state_code"
                    control={form.control}
                    render={({ field }) => (
                      <StateCombobox
                        countryCode={countryCode}
                        states={states}
                        value={field.value}
                        onValueChange={field.onChange}
                      />
                    )}
                  />
                </Field>
              )}

              <Field>
                <FieldLabel htmlFor="issued_at">{t('admin.fields.issued_at.label')}</FieldLabel>
                <Controller
                  name="issued_at"
                  control={form.control}
                  render={({ field }) => (
                    <StoreDatePicker inline value={field.value} onChange={field.onChange} />
                  )}
                />
              </Field>

              <Field>
                <FieldLabel htmlFor="expires_at">{t('admin.fields.expires_at.label')}</FieldLabel>
                <Controller
                  name="expires_at"
                  control={form.control}
                  render={({ field }) => (
                    <StoreDatePicker inline value={field.value} onChange={field.onChange} />
                  )}
                />
                <FieldDescription>
                  {t('admin.fields.tax_exemption_certificate.expires_at.help')}
                </FieldDescription>
              </Field>

              <Field>
                <FieldLabel htmlFor="issuing_authority">
                  {t('admin.fields.issuing_authority.label')}
                </FieldLabel>
                <Input id="issuing_authority" {...form.register('issuing_authority')} />
              </Field>

              <Field>
                <FieldLabel>{t('admin.fields.certificate_document.label')}</FieldLabel>
                <Controller
                  name="document_signed_id"
                  control={form.control}
                  render={({ field }) => (
                    <FileUploadField
                      value={{
                        signedId: field.value ?? null,
                        previewUrl: null,
                        cleared: false,
                      }}
                      onChange={(next) => field.onChange(next.signedId)}
                      accept="application/pdf,image/png,image/jpeg"
                      private
                    />
                  )}
                />
                <FieldDescription>{t('admin.fields.certificate_document.help')}</FieldDescription>
              </Field>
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
              {form.formState.isSubmitting
                ? t('admin.actions.creating')
                : t('admin.actions.create')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}
