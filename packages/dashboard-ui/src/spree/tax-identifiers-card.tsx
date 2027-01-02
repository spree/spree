import { type CountryCode, isCountryCode } from '@spree/core'
import { useEffect, useState } from 'react'
import { Controller, type UseFormSetError, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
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
  EmptySkeleton,
  EmptyTitle,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  InputGroupAddon,
  RelativeTime,
  RowActions,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  StatusBadge,
  useConfirm,
} from '../index'
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from '../ui/data-table'
import { CountryFlag } from './country-flag'
import { BadgeCheckIcon, FileTextIcon, PlusIcon } from './icons'
import { Section, SectionActions, SectionHeader, SectionTitle } from './section'

/** One selectable registration kind. */
interface KindOption {
  value: string
  label: string
}

/**
 * A registration as the API returns it. Declared here rather than imported
 * from an SDK: this package is headless, and the admin and seller SDKs
 * describe the same row.
 */
export interface TaxIdentifier {
  id: string
  kind: string
  value: string
  validation_status?: string | null
  validated_at?: string | null
  validatable?: boolean
  /** When a member of the company last entered it from the storefront. */
  customer_changed_at?: string | null
}

export interface TaxIdentifierParams {
  kind: string
  value: string
}

interface TaxIdentifierFormValues {
  kind: string
  value: string
}

const TAX_IDENTIFIER_DEFAULTS: TaxIdentifierFormValues = { kind: '', value: '' }

/**
 * The registration kinds Spree ships strings for. Any string is accepted by
 * the API — what a kind means is decided by whichever validator is registered
 * for it — so the merchant can type their own.
 */
export const TAX_IDENTIFIER_KINDS = ['eu_vat', 'gb_vat', 'ch_vat', 'au_abn', 'us_ein'] as const

/**
 * The flag of the registry a kind belongs to: the region code that opens it
 * (`eu_vat` → EU, `gb_vat` → GB), which also covers a plugin's kind named the
 * same way (`nz_gst`). A kind with no such prefix gets no flag.
 */
export function taxIdentifierKindFlag(kind: string): CountryCode | null {
  const code = /^([a-z]{2})_/.exec(kind)?.[1]?.toUpperCase()
  return isCountryCode(code) ? code : null
}

/**
 * Mutations differ by owner (a company's registrations hang off the company,
 * a customer's off the customer) while the panel itself does not — so the
 * owner supplies them and this stays one component.
 */
export interface TaxIdentifierMutations {
  create: (params: TaxIdentifierParams) => Promise<unknown>
  update: (id: string, params: TaxIdentifierParams) => Promise<unknown>
  remove: (id: string) => Promise<unknown>
  validate: (id: string) => Promise<unknown>
  isValidating?: boolean
  /**
   * Routes a rejected save onto the form. Supplied by the host because it is
   * the host's SDK that defines what a validation error looks like; returning
   * false means "not mine", and the error is rethrown.
   */
  mapErrors: (error: unknown, setError: UseFormSetError<TaxIdentifierFormValues>) => boolean
}

/**
 * The buyer's VAT or business number. What makes EU B2B reverse charge
 * possible, so the verdict matters as much as the number: a row nothing can
 * check reads as such rather than as merely unverified.
 */
export function TaxIdentifiersCard({
  identifiers,
  isLoading,
  mutations,
  canEdit,
}: {
  identifiers: TaxIdentifier[]
  isLoading?: boolean
  mutations: TaxIdentifierMutations
  canEdit: boolean
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const [addOpen, setAddOpen] = useState(false)
  const [editing, setEditing] = useState<TaxIdentifier | null>(null)

  async function handleDelete(identifier: TaxIdentifier) {
    const ok = await confirm({
      title: t('admin.tax_identifiers.delete_confirm.title'),
      message: t('admin.tax_identifiers.delete_confirm.message', { value: identifier.value }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await mutations.remove(identifier.id).catch(() => undefined)
  }

  return (
    <Section>
      <SectionHeader>
        <SectionTitle>
          <FileTextIcon />
          {t('admin.tax_identifiers.title')}
          {identifiers.length > 0 && <Badge variant="outline">{identifiers.length}</Badge>}
        </SectionTitle>
        {canEdit && (
          <SectionActions>
            <Button size="sm" variant="outline" onClick={() => setAddOpen(true)}>
              <PlusIcon className="size-4" />
              {t('admin.tax_identifiers.add_cta')}
            </Button>
          </SectionActions>
        )}
      </SectionHeader>

      {isLoading || identifiers.length === 0 ? (
        <Card>
          <CardContent>
            {isLoading ? (
              <EmptySkeleton className="p-4" label={t('admin.common.loading')} />
            ) : (
              <Empty className="p-4">
                <EmptyHeader>
                  <EmptyMedia variant="icon">
                    <FileTextIcon />
                  </EmptyMedia>
                  <EmptyTitle>{t('admin.tax_identifiers.empty')}</EmptyTitle>
                </EmptyHeader>
              </Empty>
            )}
          </CardContent>
        </Card>
      ) : (
        <Card>
          <Table roundedTop>
            <TableHeader>
              <TableRow>
                <TableHead>{t('admin.fields.tax_identifier.value.label')}</TableHead>
                <TableHead>{t('admin.fields.tax_identifier.kind.label')}</TableHead>
                <TableHead>{t('admin.fields.status.label')}</TableHead>
                {canEdit && <TableHead className="w-10" />}
              </TableRow>
            </TableHeader>
            <TableBody>
              {identifiers.map((identifier) => (
                <TableRow key={identifier.id}>
                  <TableCell className="font-medium tabular-nums">{identifier.value}</TableCell>
                  <TableCell>
                    <span className="inline-flex items-center gap-2 whitespace-nowrap">
                      <TaxIdentifierKindFlag kind={identifier.kind} />
                      {t(`admin.tax_identifiers.kinds.${identifier.kind}`, {
                        defaultValue: identifier.kind,
                      })}
                    </span>
                  </TableCell>
                  <TableCell>
                    {identifier.validation_status ? (
                      <StatusBadge
                        status={identifier.validation_status}
                        label={t(
                          `admin.tax_identifiers.validation_status.${identifier.validation_status}`,
                          { defaultValue: identifier.validation_status },
                        )}
                      />
                    ) : (
                      <Badge variant="secondary">
                        {t('admin.tax_identifiers.validation_status.not_checked')}
                      </Badge>
                    )}
                    {identifier.validated_at && (
                      <div className="text-muted-foreground text-xs">
                        <RelativeTime
                          iso={identifier.validated_at}
                          prefix={t('admin.tax_identifiers.checked_prefix')}
                        />
                      </div>
                    )}
                    {identifier.customer_changed_at && (
                      <div className="text-muted-foreground text-xs">
                        <RelativeTime
                          iso={identifier.customer_changed_at}
                          prefix={t('admin.tax_identifiers.customer_changed_prefix')}
                        />
                      </div>
                    )}
                    {!identifier.validatable && (
                      <div className="text-muted-foreground text-xs">
                        {t('admin.tax_identifiers.not_validatable')}
                      </div>
                    )}
                  </TableCell>
                  {canEdit && (
                    <TableCell className="w-10 text-right">
                      <RowActions
                        actions={[
                          {
                            key: 'validate',
                            label: t('admin.tax_identifiers.validate_action'),
                            icon: <BadgeCheckIcon className="size-4" />,
                            disabled: !identifier.validatable || mutations.isValidating,
                            onSelect: () =>
                              mutations.validate(identifier.id).catch(() => undefined),
                          },
                          { key: 'edit', onSelect: () => setEditing(identifier) },
                          {
                            key: 'delete',
                            destructive: true,
                            onSelect: () => handleDelete(identifier),
                          },
                        ]}
                      />
                    </TableCell>
                  )}
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </Card>
      )}

      {addOpen && (
        <TaxIdentifierSheet
          open
          onOpenChange={setAddOpen}
          mapErrors={mutations.mapErrors}
          onSubmit={(params) => mutations.create(params)}
        />
      )}
      {editing && (
        <TaxIdentifierSheet
          open
          identifier={editing}
          onOpenChange={(next) => {
            if (!next) setEditing(null)
          }}
          mapErrors={mutations.mapErrors}
          onSubmit={(params) => mutations.update(editing.id, params)}
        />
      )}
    </Section>
  )
}

function TaxIdentifierSheet({
  open,
  onOpenChange,
  identifier,
  onSubmit,
  mapErrors,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
  identifier?: TaxIdentifier
  onSubmit: (params: TaxIdentifierParams) => Promise<unknown>
  mapErrors: (error: unknown, setError: UseFormSetError<TaxIdentifierFormValues>) => boolean
}) {
  const { t } = useTranslation()
  const form = useForm<TaxIdentifierFormValues>({ defaultValues: TAX_IDENTIFIER_DEFAULTS })

  useEffect(() => {
    if (open) {
      form.reset(
        identifier ? { kind: identifier.kind, value: identifier.value } : TAX_IDENTIFIER_DEFAULTS,
      )
    }
  }, [open, identifier, form])

  async function handleSubmit(values: TaxIdentifierFormValues) {
    try {
      await onSubmit({ kind: values.kind, value: values.value })
      onOpenChange(false)
    } catch (err) {
      // The host maps its own SDK's errors: this package knows nothing about
      // either SDK, and a thrown error it cannot read is the host's to report.
      if (!mapErrors(err, form.setError)) throw err
    }
  }

  const { errors } = form.formState
  // The mapper always seeds `root` with the server's summary, as a safety net
  // for errors whose field is not on screen. Here both fields are, so showing
  // it as well repeats the same sentence twice in one small form.
  const rootIsRepeated = Boolean(errors.kind || errors.value)

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>
            {identifier
              ? t('admin.tax_identifiers.edit_title')
              : t('admin.tax_identifiers.add_title')}
          </SheetTitle>
          <SheetDescription>{t('admin.tax_identifiers.dialog_description')}</SheetDescription>
        </SheetHeader>
        <form
          onSubmit={(event) => {
            // This sheet can be rendered inside another form; stopping the
            // bubbled submit keeps the outer form from also submitting.
            form.handleSubmit(handleSubmit)(event)
            event.stopPropagation()
          }}
          className="flex min-h-0 flex-1 flex-col"
        >
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-5">
            <FieldGroup>
              {errors.root?.message && !rootIsRepeated && (
                <p className="text-destructive text-base" role="alert">
                  {errors.root.message}
                </p>
              )}
              <Field>
                <FieldLabel htmlFor="tax-identifier-kind">
                  {t('admin.fields.tax_identifier.kind.label')}
                </FieldLabel>
                <Controller
                  name="kind"
                  control={form.control}
                  rules={{ required: t('admin.fields.tax_identifier.kind.required') }}
                  render={({ field }) => (
                    <TaxIdentifierKindCombobox
                      id="tax-identifier-kind"
                      value={field.value}
                      onValueChange={field.onChange}
                    />
                  )}
                />
                <FieldDescription>{t('admin.fields.tax_identifier.kind.help')}</FieldDescription>
                <FieldError errors={[errors.kind]} />
              </Field>

              <Field>
                <FieldLabel htmlFor="tax-identifier-value">
                  {t('admin.fields.tax_identifier.value.label')}
                </FieldLabel>
                <Input
                  id="tax-identifier-value"
                  placeholder={t('admin.fields.tax_identifier.value.placeholder')}
                  aria-invalid={!!errors.value || undefined}
                  {...form.register('value', {
                    required: t('admin.fields.tax_identifier.value.required'),
                  })}
                />
                <FieldError errors={[errors.value]} />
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
              {form.formState.isSubmitting ? t('admin.actions.saving') : t('admin.actions.save')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

/**
 * Picks a registration kind. The list seeds the picker rather than closing
 * it: any string is a valid kind, and only the validator registered for one
 * decides what it means.
 *
 * A Combobox rather than a Select: the registrations card renders inside a
 * page card, and Base UI's Select popup does not survive that portal nesting.
 */
export function TaxIdentifierKindCombobox({
  id,
  value,
  onValueChange,
  invalid,
  'aria-label': ariaLabel,
}: {
  /** Forwarded to the input so a `<FieldLabel htmlFor>` can target it. */
  id?: string
  value: string
  onValueChange: (kind: string) => void
  invalid?: boolean
  /** Names the input where no visible label does, as in a row of several. */
  'aria-label'?: string
}) {
  const { t } = useTranslation()
  const kindOptions = TAX_IDENTIFIER_KINDS.map((kind) => ({
    value: kind,
    label: t(`admin.tax_identifiers.kinds.${kind}`, { defaultValue: kind }),
  }))
  const selected = kindOptions.find((o) => o.value === value) ?? null

  return (
    <Combobox
      items={kindOptions}
      value={selected}
      // A stored kind outside the list still shows when the picker mounts.
      defaultInputValue={selected ? undefined : value}
      onValueChange={(option: KindOption | null) => onValueChange(option?.value ?? '')}
      // A kind matching no item has to be read from the input itself. Only
      // genuine typing: picking an option also rewrites the input, to the
      // label rather than the key.
      onInputValueChange={(input: string, details: { reason?: string }) => {
        if (details.reason === 'input-change') onValueChange(input)
      }}
      itemToStringLabel={(option: KindOption | null) => option?.label ?? ''}
      itemToStringValue={(option: KindOption | null) => option?.value ?? ''}
    >
      <ComboboxInput
        id={id}
        aria-label={ariaLabel}
        aria-invalid={invalid || undefined}
        placeholder={t('admin.tax_identifiers.select_kind')}
      >
        {value && taxIdentifierKindFlag(value) && (
          <InputGroupAddon align="inline-start">
            <TaxIdentifierKindFlag kind={value} />
          </InputGroupAddon>
        )}
      </ComboboxInput>
      <ComboboxContent>
        <ComboboxEmpty>{t('admin.common.no_results')}</ComboboxEmpty>
        <ComboboxList>
          {(option: KindOption) => (
            <ComboboxItem key={option.value} value={option}>
              <TaxIdentifierKindFlag kind={option.value} />
              {option.label}
            </ComboboxItem>
          )}
        </ComboboxList>
      </ComboboxContent>
    </Combobox>
  )
}

function TaxIdentifierKindFlag({ kind }: { kind: string }) {
  const iso = taxIdentifierKindFlag(kind)
  return iso ? <CountryFlag iso={iso} /> : null
}
