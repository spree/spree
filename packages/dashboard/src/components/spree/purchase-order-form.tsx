import type { Supplier } from '@spree/admin-sdk'
import { type CurrencyCode, currencyParts, isDecimalString, normalizeMoneyInput } from '@spree/core'
import {
  CurrencySelect,
  PageHeader,
  ResourceCombobox,
  StoreDatePicker,
  useMoneyLocale,
  useStockLocations,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  FieldDescription,
  FieldGroup,
  FieldLabel,
  Input,
  ResourceLayout,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Textarea,
} from '@spree/dashboard-ui'
import { PackageIcon, PlusIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { supplierAutocompleteProps } from '../../hooks/use-suppliers'
import { SupplierSheet } from './supplier-sheet'
import { type CostedVariantLine, type VariantLine, VariantLineEditor } from './variant-line-editor'

export interface PurchaseOrderFormValues {
  supplierId: string
  destinationId: string
  currency?: CurrencyCode
  expectedAt?: string
  cancelBy?: string
  reference: string
  notes: string
  lines: VariantLine[]
}

export interface PurchaseOrderSubmitValues extends PurchaseOrderFormValues {
  lines: CostedVariantLine[]
}

// A cleared cost input is not zero — it is nothing, which the server rejects
// field-by-field. Read in the admin's own format, so the value checked is the
// canonical value sent.
function costedLine(line: VariantLine, locale: string): CostedVariantLine | undefined {
  const unitCost = normalizeMoneyInput(line.unitCost, locale)
  if (line.quantity <= 0 || !isDecimalString(unitCost) || unitCost.startsWith('-')) return undefined
  return { ...line, unitCost }
}

function costedLines(lines: VariantLine[], locale: string): CostedVariantLine[] | undefined {
  const costed = lines.map((line) => costedLine(line, locale)).filter((line) => line !== undefined)
  return costed.length === lines.length ? costed : undefined
}

export const EMPTY_PURCHASE_ORDER: PurchaseOrderFormValues = {
  supplierId: '',
  destinationId: '',
  currency: undefined,
  expectedAt: undefined,
  cancelBy: undefined,
  reference: '',
  notes: '',
  lines: [],
}

/**
 * What a draft purchase order is made of, for the screen that opens one and
 * the screen that corrects it.
 *
 * Shared because the two are the same form: an order is editable for exactly
 * as long as it is a draft, so "create" and "edit" differ only in where the
 * values start and what the button says.
 */
export function PurchaseOrderForm({
  initial,
  title,
  backTo,
  currencyLocked = false,
  submitLabel,
  pendingLabel,
  pending,
  onSubmit,
  onCancel,
}: {
  initial: PurchaseOrderFormValues
  /** Page title; the form owns the header so its actions sit with the others. */
  title: string
  /** Where the header's back arrow goes — the list, or the order being edited. */
  backTo: string
  /**
   * Fix the currency. Every line cost is denominated in it, so changing it on
   * a saved order would silently reprice the whole document.
   */
  currencyLocked?: boolean
  submitLabel: string
  pendingLabel: string
  pending: boolean
  onSubmit: (values: PurchaseOrderSubmitValues) => void
  onCancel: () => void
}) {
  const { t } = useTranslation()
  const { data: stockLocations } = useStockLocations({ limit: 100 })
  const locations = stockLocations?.data ?? []
  const locationItems = locations.map((location) => ({ value: location.id, label: location.name }))

  const [supplierId, setSupplierId] = useState(initial.supplierId)
  const [destinationId, setDestinationId] = useState(initial.destinationId)
  const [currency, setCurrency] = useState<CurrencyCode | undefined>(initial.currency)
  const [expectedAt, setExpectedAt] = useState<string | undefined>(initial.expectedAt)
  const [cancelBy, setCancelBy] = useState<string | undefined>(initial.cancelBy)
  const [reference, setReference] = useState(initial.reference)
  const [notes, setNotes] = useState(initial.notes)
  // Saved costs arrive canonical ("3.80") and are shown with the admin's own
  // decimal mark, so an untouched cost reads back unchanged.
  const moneyLocale = useMoneyLocale()
  const [lines, setLines] = useState<VariantLine[]>(() => {
    const { decimal } = currencyParts(initial.currency ?? 'USD', moneyLocale)
    return initial.lines.map((line) =>
      line.unitCost ? { ...line, unitCost: line.unitCost.replace('.', decimal) } : line,
    )
  })
  const [creatingSupplier, setCreatingSupplier] = useState(false)
  const [pickerOpen, setPickerOpen] = useState(false)

  const submitLines = costedLines(lines, moneyLocale)
  const canSubmit = !!supplierId && !!destinationId && !!submitLines

  const detailsCard = (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.purchase_orders.details_title')}</CardTitle>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          <Field>
            <FieldLabel htmlFor="supplier">{t('admin.purchase_orders.fields.supplier')}</FieldLabel>
            {/* Searchable rather than a capped list: a wholesaler can hold
                more suppliers than one page of a Select would show, and a
                Select says nothing about the ones it left out. */}
            <ResourceCombobox<Supplier>
              {...supplierAutocompleteProps('purchase-order-supplier-picker')}
              id="supplier"
              value={supplierId}
              onChange={(id) => setSupplierId(id ?? '')}
              placeholder={t('admin.purchase_orders.fields.supplier_placeholder')}
              // Buying from someone new is part of raising the order, not a
              // detour through another screen — so it sits in the dropdown the
              // merchant already opened looking for them.
              action={{
                label: t('admin.suppliers.new_title'),
                onSelect: () => setCreatingSupplier(true),
              }}
            />
          </Field>

          <Field>
            <FieldLabel htmlFor="destination">
              {t('admin.purchase_orders.fields.destination')}
            </FieldLabel>
            {/* `items` rather than a render-prop: Base UI resolves the trigger
                label from it, and a render-prop suppresses the placeholder
                while nothing is chosen. */}
            <Select items={locationItems} value={destinationId} onValueChange={setDestinationId}>
              <SelectTrigger id="destination">
                <SelectValue
                  placeholder={t('admin.purchase_orders.fields.destination_placeholder')}
                />
              </SelectTrigger>
              <SelectContent>
                {locations.map((location) => (
                  <SelectItem key={location.id} value={location.id}>
                    {location.name}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </Field>

          <Field>
            <FieldLabel htmlFor="currency">{t('admin.purchase_orders.fields.currency')}</FieldLabel>
            {/* A foreign-currency purchase order is legitimate; leaving
                this alone takes the store's own currency. */}
            <CurrencySelect
              id="currency"
              value={currency}
              onChange={setCurrency}
              disabled={currencyLocked}
            />
            {currencyLocked && (
              <FieldDescription>
                {t('admin.purchase_orders.fields.currency_locked')}
              </FieldDescription>
            )}
          </Field>

          <Field>
            <FieldLabel>{t('admin.purchase_orders.fields.expected_at')}</FieldLabel>
            {/* A calendar date, not an instant: the day the supplier
                promised means the same day in every timezone. */}
            <StoreDatePicker
              value={expectedAt}
              onChange={(value) => setExpectedAt(value ?? undefined)}
              placeholder={t('admin.purchase_orders.fields.expected_at_placeholder')}
              className="shadow-none"
            />
          </Field>

          <Field>
            <FieldLabel>{t('admin.purchase_orders.fields.cancel_by')}</FieldLabel>
            {/* The day after which the goods are no longer wanted — a date for
                the same reason the expected day is. Nothing cancels itself. */}
            <StoreDatePicker
              value={cancelBy}
              onChange={(value) => setCancelBy(value ?? undefined)}
              placeholder={t('admin.purchase_orders.fields.cancel_by_placeholder')}
              className="shadow-none"
            />
          </Field>

          <Field>
            <FieldLabel htmlFor="reference">
              {t('admin.purchase_orders.fields.reference')}
            </FieldLabel>
            <Input
              id="reference"
              placeholder={t('admin.purchase_orders.fields.reference_placeholder')}
              value={reference}
              onChange={(event) => setReference(event.target.value)}
            />
          </Field>

          <Field>
            <FieldLabel htmlFor="notes">{t('admin.purchase_orders.fields.notes')}</FieldLabel>
            <Textarea id="notes" value={notes} onChange={(event) => setNotes(event.target.value)} />
          </Field>
        </FieldGroup>
      </CardContent>
    </Card>
  )

  const itemsCard = (
    <Section>
      <SectionHeader>
        <SectionTitle tint="orange">
          <PackageIcon />
          {t('admin.purchase_orders.items_title')}
          {lines.length > 0 && <Badge variant="outline">{lines.length}</Badge>}
        </SectionTitle>
        {lines.length > 0 && (
          <SectionActions>
            <Button type="button" variant="outline" size="sm" onClick={() => setPickerOpen(true)}>
              <PlusIcon className="size-4" />
              {t('admin.inventory_lines.add_label')}
            </Button>
          </SectionActions>
        )}
      </SectionHeader>
      <Card>
        {/* No warehouse filter, unlike a transfer: buying stock in is how a
            merchant gets what they do not have. */}
        <VariantLineEditor
          lines={lines}
          onChange={setLines}
          currency={currency}
          quantityLabel={t('admin.purchase_orders.columns.quantity_ordered')}
          withCost
          pickerOpen={pickerOpen}
          onPickerOpenChange={setPickerOpen}
        />
      </Card>
    </Section>
  )

  return (
    <>
      <ResourceLayout
        header={
          <PageHeader
            title={title}
            backTo={backTo}
            actions={
              <>
                <Button type="button" variant="outline" onClick={onCancel}>
                  {t('admin.actions.cancel')}
                </Button>
                <Button
                  type="button"
                  onClick={() =>
                    submitLines &&
                    onSubmit({
                      supplierId,
                      destinationId,
                      currency,
                      expectedAt,
                      cancelBy,
                      reference,
                      notes,
                      lines: submitLines,
                    })
                  }
                  disabled={!canSubmit || pending}
                >
                  {pending ? pendingLabel : submitLabel}
                </Button>
              </>
            }
          />
        }
        main={itemsCard}
        sidebar={detailsCard}
      />

      {creatingSupplier && (
        <SupplierSheet
          open
          onOpenChange={(open) => !open && setCreatingSupplier(false)}
          onCreated={(supplier) => setSupplierId(supplier.id)}
        />
      )}
    </>
  )
}
