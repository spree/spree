import type { Discount, Fee, FeeCreateParams, Order, TaxLine } from '@spree/admin-sdk'
import {
  type CurrencyCode,
  compareMoney,
  FEE_KINDS,
  type FeeKind,
  isDecimalString,
  isZeroMoney,
  sumMoney,
} from '@spree/core'
import {
  adminClient,
  currencyParts,
  formatMoney,
  Money,
  percentOf,
  RecordItem,
  RecordItems,
  toastMutationError,
  useMetadataSheet,
  ViewMetadataMenuItem,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardContent,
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
  FieldGroup,
  FieldLabel,
  hasMetadata,
  Input,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BanknoteIcon,
  EllipsisVerticalIcon,
  PlusIcon,
  ReceiptTextIcon,
  TagIcon,
  TrashIcon,
} from '@spree/dashboard-ui/icons'
import i18n from 'i18next'
import { type FormEvent, type ReactNode, useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  useOrderAdjustmentLinesMutation,
  useOrderDiscounts,
  useOrderFees,
  useOrderTaxLines,
} from '../../../hooks/use-order'
import {
  groupTaxLines,
  showsTaxabilityReason,
  type TaxLineGroup,
} from '../../../lib/tax-line-groups'
import { MANUAL_FEE_KINDS } from '../../../schemas/order'

/** The API accepts any kind string, so unknown values fall back to the raw value. */
function feeKindLabel(kind: string) {
  return (FEE_KINDS as readonly string[]).includes(kind)
    ? i18n.t(`admin.orders.detail.adjustment_lines.fee_kind_${kind}`)
    : kind
}

/** A row's menu, or nothing when it has no actions. */
function AdjustmentActions({
  metadata,
  onViewMetadata,
  onDelete,
  deleting,
}: {
  metadata: Record<string, unknown> | null
  onViewMetadata: () => void
  onDelete?: () => void
  deleting?: boolean
}) {
  if (!onDelete && !hasMetadata(metadata)) return null

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button
          variant="ghost"
          size="icon-xs"
          disabled={deleting}
          aria-label={i18n.t('admin.actions.actions_menu')}
        >
          <EllipsisVerticalIcon className="size-4" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end">
        <ViewMetadataMenuItem metadata={metadata} onClick={onViewMetadata} />
        {onDelete && (
          <DropdownMenuItem variant="destructive" onClick={onDelete}>
            <TrashIcon className="size-4" />
            {i18n.t('admin.actions.delete')}
          </DropdownMenuItem>
        )}
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

/** The certificate line under an exempt tax row, or nothing. */
function taxExemptionDetail(group: TaxLineGroup): string | null {
  const number = group.exemption?.certificate_number
  if (group.taxabilityReason !== 'customer_exempt' || !number) return null

  // The name the reason had when the sale was taxed; older lines carry only the code.
  const reason = group.exemption?.reason_name ?? group.exemption?.reason_code

  return reason
    ? i18n.t('admin.orders.detail.adjustment_lines.tax_exempt_certificate', {
        reason,
        number,
      })
    : i18n.t('admin.orders.detail.adjustment_lines.tax_exempt_certificate_number', {
        number,
      })
}

/** The order's tax by rate. Absent while there is none, unless it could not be read. */
export function TaxLinesCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { data, isError } = useOrderTaxLines(order.id)
  const taxLines = data?.data ?? []
  if (taxLines.length === 0 && !isError) return null

  return (
    <TaxLinesSection
      taxLines={taxLines}
      currency={order.currency}
      emptyMessage={t('admin.errors.failed_to_load')}
    />
  )
}

/** Says why a placed order carries no tax. */
export function OrderTaxNote({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { data, isSuccess } = useOrderTaxLines(order.id)
  if (!order.completed_at || !isSuccess || data.data.length > 0) return null

  return (
    <p className="pb-3 text-muted-foreground text-xs">
      {t('admin.orders.detail.adjustment_lines.taxes_unmatched')}
    </p>
  )
}

const ADJUSTMENTS = {
  discount: {
    label: 'admin.orders.detail.adjustment_lines.add_discount',
    Dialog: AddDiscountDialog,
  },
  fee: { label: 'admin.orders.detail.adjustment_lines.add_fee', Dialog: AddFeeDialog },
}

function AddAdjustmentButton({
  order,
  kind,
  inSection = false,
}: {
  order: Order
  kind: keyof typeof ADJUSTMENTS
  /** Beside its section's title, which already says what is added. */
  inSection?: boolean
}) {
  const { t } = useTranslation()
  const [open, setOpen] = useState(false)
  const { label, Dialog: AddDialog } = ADJUSTMENTS[kind]

  return (
    <>
      <Button
        type="button"
        variant={inSection ? 'outline' : 'ghost'}
        size="sm"
        onClick={() => setOpen(true)}
        aria-label={t(label)}
      >
        <PlusIcon className="size-4" />
        {inSection ? t('admin.actions.add') : t(label)}
      </Button>
      <AddDialog order={order} open={open} onOpenChange={setOpen} />
    </>
  )
}

/**
 * Offers the order's first discount and first fee, under the totals they
 * change. Once there is one, its own section offers the next.
 */
export function OrderAdjustmentActions({ order }: { order: Order }) {
  const discounts = useOrderDiscounts(order.id)
  const fees = useOrderFees(order.id)
  const offersDiscount = discounts.data?.data.length === 0
  const offersFee = fees.data?.data.length === 0
  if (!offersDiscount && !offersFee) return null

  return (
    <>
      <div className="mx-5 border-border-subtle border-t" />
      <div className="flex flex-wrap gap-1 px-2 py-2">
        {offersDiscount && <AddAdjustmentButton order={order} kind="discount" />}
        {offersFee && <AddAdjustmentButton order={order} kind="fee" />}
      </div>
    </>
  )
}

/**
 * A purchase's tax, one row per rate. Read-only, so the cart page shows its
 * tax the way the order page does.
 */
export function TaxLinesSection({
  taxLines,
  currency,
  emptyMessage,
}: {
  taxLines: TaxLine[]
  currency: CurrencyCode
  emptyMessage: string
}) {
  const { t } = useTranslation()
  const taxGroups = groupTaxLines(taxLines, currency)

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <ReceiptTextIcon className="size-4" />
          {t('admin.orders.detail.adjustment_lines.taxes')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        {taxGroups.length === 0 ? (
          <CardContent>
            <p className="text-base text-muted-foreground">{emptyMessage}</p>
          </CardContent>
        ) : (
          <RecordItems>
            {taxGroups.map((group) => (
              <RecordItem
                key={group.key}
                title={group.label}
                status={
                  showsTaxabilityReason(group) && (
                    <Badge variant="secondary">
                      {t(
                        `admin.orders.detail.adjustment_lines.taxability_reason.${group.taxabilityReason}`,
                        { defaultValue: group.taxabilityReason ?? undefined },
                      )}
                    </Badge>
                  )
                }
                details={[taxExemptionDetail(group)]}
                amount={<Money amount={group.amount} currency={currency} />}
              />
            ))}
          </RecordItems>
        )}
      </Card>
    </Section>
  )
}

/** The order's discounts. Absent while there are none, unless they could not be read. */
export function OrderDiscountsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const orderId = order.id
  const confirm = useConfirm()

  const { data, isError } = useOrderDiscounts(orderId)
  const discounts = data?.data ?? []
  const deleteDiscountMutation = useOrderAdjustmentLinesMutation(orderId, (id: string) =>
    adminClient.orders.discounts.delete(orderId, id),
  )

  async function handleDeleteDiscount(row: Discount) {
    const confirmed = await confirm({
      title: t('admin.orders.detail.adjustment_lines.delete_discount_title'),
      message: t('admin.orders.detail.adjustment_lines.delete_discount_message', {
        label: row.label,
      }),
      confirmLabel: t('admin.actions.delete'),
      variant: 'destructive',
    })
    if (confirmed) deleteDiscountMutation.mutate(row.id, { onError: toastMutationError })
  }

  if (discounts.length === 0 && !isError) return null

  return (
    <DiscountsSection
      discounts={discounts}
      action={<AddAdjustmentButton order={order} kind="discount" inSection />}
      currency={order.currency}
      emptyMessage={t('admin.errors.failed_to_load')}
      // Only promotion rows are system-owned; anything else is admin-entered and deletable.
      onDelete={(row) => (row.kind === 'promotion' ? undefined : () => handleDeleteDiscount(row))}
      deleting={deleteDiscountMutation.isPending}
    />
  )
}

/**
 * A purchase's discounts. Without `action` and `onDelete` it is read-only,
 * as on the cart page; the metadata of a row can still be viewed.
 */
export function DiscountsSection({
  discounts,
  currency,
  action,
  onDelete,
  deleting,
  emptyMessage,
}: {
  discounts: Discount[]
  currency: CurrencyCode
  action?: ReactNode
  onDelete?: (row: Discount) => (() => void) | undefined
  deleting?: boolean
  /** What an empty list says; the order's wording unless given. */
  emptyMessage?: string
}) {
  const { t } = useTranslation()
  const metadataSheet = useMetadataSheet()
  const discountRows = discounts

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="pink">
          <TagIcon className="size-4" />
          {t('admin.orders.detail.adjustment_lines.discounts')}
        </SectionTitle>
        {action && <SectionActions>{action}</SectionActions>}
      </SectionHeader>
      <Card>
        {discountRows.length === 0 ? (
          <CardContent>
            <p className="text-base text-muted-foreground">
              {emptyMessage ?? t('admin.orders.detail.adjustment_lines.discounts_empty')}
            </p>
          </CardContent>
        ) : (
          <RecordItems>
            {discountRows.map((row) => (
              <RecordItem
                key={row.id}
                title={row.label}
                status={row.code && <Badge variant="outline">{row.code}</Badge>}
                details={[
                  row.kind === 'promotion'
                    ? t('admin.orders.detail.adjustment_lines.kind_promotion')
                    : t('admin.orders.detail.adjustment_lines.kind_manual'),
                ]}
                amount={<Money amount={row.amount} currency={currency} />}
                actions={
                  <AdjustmentActions
                    metadata={row.metadata}
                    onViewMetadata={() => metadataSheet.show(row.metadata)}
                    onDelete={onDelete?.(row)}
                    deleting={deleting}
                  />
                }
              />
            ))}
          </RecordItems>
        )}

        {metadataSheet.sheet}
      </Card>
    </Section>
  )
}

/** The order's fees. Absent while there are none, unless they could not be read. */
export function FeesCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const orderId = order.id
  const confirm = useConfirm()

  const { data, isError } = useOrderFees(orderId)
  const fees = data?.data ?? []
  const deleteFeeMutation = useOrderAdjustmentLinesMutation(orderId, (id: string) =>
    adminClient.orders.fees.delete(orderId, id),
  )

  async function handleDeleteFee(row: Fee) {
    const confirmed = await confirm({
      title: t('admin.orders.detail.adjustment_lines.delete_fee_title'),
      message: t('admin.orders.detail.adjustment_lines.delete_fee_message', { label: row.label }),
      confirmLabel: t('admin.actions.delete'),
      variant: 'destructive',
    })
    if (confirmed) deleteFeeMutation.mutate(row.id, { onError: toastMutationError })
  }

  if (fees.length === 0 && !isError) return null

  return (
    <FeesSection
      fees={fees}
      action={<AddAdjustmentButton order={order} kind="fee" inSection />}
      currency={order.currency}
      emptyMessage={t('admin.errors.failed_to_load')}
      onDelete={(row) => () => handleDeleteFee(row)}
      deleting={deleteFeeMutation.isPending}
    />
  )
}

/**
 * A purchase's fees. Without `action` and `onDelete` it is read-only, as on
 * the cart page; the metadata of a row can still be viewed.
 */
export function FeesSection({
  fees,
  currency,
  action,
  onDelete,
  deleting,
  emptyMessage,
}: {
  fees: Fee[]
  currency: CurrencyCode
  action?: ReactNode
  onDelete?: (row: Fee) => (() => void) | undefined
  deleting?: boolean
  /** What an empty list says; the order's wording unless given. */
  emptyMessage?: string
}) {
  const { t } = useTranslation()
  const metadataSheet = useMetadataSheet()
  const feeRows = fees

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <BanknoteIcon className="size-4" />
          {t('admin.orders.detail.adjustment_lines.fees')}
        </SectionTitle>
        {action && <SectionActions>{action}</SectionActions>}
      </SectionHeader>
      <Card>
        {feeRows.length === 0 ? (
          <CardContent>
            <p className="text-base text-muted-foreground">
              {emptyMessage ?? t('admin.orders.detail.adjustment_lines.fees_empty')}
            </p>
          </CardContent>
        ) : (
          <RecordItems>
            {feeRows.map((row) => (
              <RecordItem
                key={row.id}
                title={row.label}
                details={[row.kind && feeKindLabel(row.kind)]}
                amount={<Money amount={row.amount} currency={currency} />}
                actions={
                  <AdjustmentActions
                    metadata={row.metadata}
                    onViewMetadata={() => metadataSheet.show(row.metadata)}
                    onDelete={onDelete?.(row)}
                    deleting={deleting}
                  />
                }
              />
            ))}
          </RecordItems>
        )}

        {metadataSheet.sheet}
      </Card>
    </Section>
  )
}

function AddDiscountDialog({
  order,
  open,
  onOpenChange,
}: {
  order: Order
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t, i18n } = useTranslation()
  const orderId = order.id
  const [target, setTarget] = useState('order')
  const [valueType, setValueType] = useState('flat')
  const [value, setValue] = useState('')

  const mutation = useOrderAdjustmentLinesMutation(
    orderId,
    (params: {
      label: string
      value: string
      value_type: 'flat' | 'percent'
      line_item_id?: string
    }) => adminClient.orders.discounts.create(orderId, params),
  )

  const targetOptions = [
    { value: 'order', label: t('admin.orders.detail.adjustment_lines.target_order') },
    ...(order.items ?? []).map((item) => ({ value: item.id, label: item.name ?? item.id })),
  ]
  const valueTypeOptions = [
    { value: 'flat', label: t('admin.orders.detail.adjustment_lines.value_type_flat') },
    { value: 'percent', label: t('admin.orders.detail.adjustment_lines.value_type_percent') },
  ]
  const { symbol: currencySymbol } = currencyParts(order.currency, i18n.language)

  function handleSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    const fd = new FormData(e.currentTarget)
    mutation.mutate(
      {
        label: fd.get('label') as string,
        value,
        value_type: valueType as 'flat' | 'percent',
        ...(target !== 'order' ? { line_item_id: target } : {}),
      },
      {
        onSuccess: () => {
          setValue('')
          onOpenChange(false)
        },
        onError: toastMutationError,
      },
    )
  }

  // Mirrors Orders::AddManualDiscount: percent applies to the already-
  // discounted line amounts, clamped so no line goes below zero.
  const positive = (amount: string | null | undefined) =>
    isDecimalString(amount) && compareMoney(amount, '0') > 0 ? amount : '0'
  let previewAmount: string | null = null
  if (valueType === 'percent' && isDecimalString(value) && compareMoney(value, '0') > 0) {
    const items = order.items ?? []
    const base =
      target === 'order'
        ? sumMoney(items.map((item) => positive(item.discounted_amount)))
        : positive(items.find((item) => item.id === target)?.discounted_amount)
    if (!isZeroMoney(base)) {
      const discount = percentOf(base, value, order.currency)
      previewAmount = compareMoney(discount, base) > 0 ? base : discount
    }
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.adjustment_lines.add_discount')}</DialogTitle>
          <DialogDescription>
            {t('admin.orders.detail.adjustment_lines.add_discount_description')}
          </DialogDescription>
        </DialogHeader>
        <form onSubmit={handleSubmit}>
          <DialogBody>
            <FieldGroup>
              <Field>
                <FieldLabel htmlFor="discount-label">
                  {t('admin.orders.detail.adjustment_lines.label_field')}
                </FieldLabel>
                <Input id="discount-label" name="label" required />
              </Field>
              <div className="grid grid-cols-2 gap-3">
                <Field>
                  <FieldLabel htmlFor="discount-value">
                    {t('admin.orders.detail.adjustment_lines.value_field')}
                  </FieldLabel>
                  <InputGroup>
                    {valueType === 'percent' ? null : (
                      <InputGroupAddon>
                        <InputGroupText>{currencySymbol}</InputGroupText>
                      </InputGroupAddon>
                    )}
                    <InputGroupInput
                      id="discount-value"
                      name="value"
                      type="number"
                      step="any"
                      min="0.01"
                      value={value}
                      onChange={(e) => setValue(e.target.value)}
                      required
                    />
                    {valueType === 'percent' ? (
                      <InputGroupAddon align="inline-end">
                        <InputGroupText>%</InputGroupText>
                      </InputGroupAddon>
                    ) : null}
                  </InputGroup>
                </Field>
                <Field>
                  <FieldLabel>
                    {t('admin.orders.detail.adjustment_lines.value_type_field')}
                  </FieldLabel>
                  <Select
                    items={valueTypeOptions}
                    value={valueType}
                    onValueChange={(v) => setValueType(v as string)}
                  >
                    <SelectTrigger>
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      {valueTypeOptions.map((option) => (
                        <SelectItem key={option.value} value={option.value}>
                          {option.label}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                </Field>
              </div>
              <Field>
                <FieldLabel>{t('admin.orders.detail.adjustment_lines.target_field')}</FieldLabel>
                <Select
                  items={targetOptions}
                  value={target}
                  onValueChange={(v) => setTarget(v as string)}
                >
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {targetOptions.map((option) => (
                      <SelectItem key={option.value} value={option.value}>
                        {option.label}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </Field>
              {previewAmount !== null && (
                <p className="text-base text-muted-foreground">
                  {t('admin.orders.detail.adjustment_lines.percent_preview', {
                    amount: formatMoney(previewAmount, order.currency, i18n.language),
                  })}
                </p>
              )}
            </FieldGroup>
          </DialogBody>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={mutation.isPending}>
              {mutation.isPending
                ? t('admin.actions.saving')
                : t('admin.orders.detail.adjustment_lines.add_discount')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}

function AddFeeDialog({
  order,
  open,
  onOpenChange,
}: {
  order: Order
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const orderId = order.id
  const [target, setTarget] = useState('order')
  const [kind, setKind] = useState<FeeKind>('surcharge')

  const mutation = useOrderAdjustmentLinesMutation(orderId, (params: FeeCreateParams) =>
    adminClient.orders.fees.create(orderId, params),
  )

  const targetOptions = [
    { value: 'order', label: t('admin.orders.detail.adjustment_lines.target_order') },
    ...(order.items ?? []).map((item) => ({ value: item.id, label: item.name ?? item.id })),
  ]

  const kindOptions = MANUAL_FEE_KINDS.map((value) => ({
    value,
    label: t(`admin.orders.detail.adjustment_lines.fee_kind_${value}`),
  }))
  const { symbol: currencySymbol } = currencyParts(order.currency, i18n.language)

  function handleSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    const fd = new FormData(e.currentTarget)
    mutation.mutate(
      {
        label: fd.get('label') as string,
        amount: fd.get('amount') as string,
        kind,
        ...(target !== 'order' ? { line_item_id: target } : {}),
      },
      { onSuccess: () => onOpenChange(false), onError: toastMutationError },
    )
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.adjustment_lines.add_fee')}</DialogTitle>
          <DialogDescription>
            {t('admin.orders.detail.adjustment_lines.add_fee_description')}
          </DialogDescription>
        </DialogHeader>
        <form onSubmit={handleSubmit}>
          <DialogBody>
            <FieldGroup>
              <Field>
                <FieldLabel htmlFor="fee-label">
                  {t('admin.orders.detail.adjustment_lines.label_field')}
                </FieldLabel>
                <Input id="fee-label" name="label" required />
              </Field>
              <div className="grid grid-cols-2 gap-3">
                <Field>
                  <FieldLabel htmlFor="fee-amount">
                    {t('admin.orders.detail.adjustment_lines.amount_field')}
                  </FieldLabel>
                  <InputGroup>
                    <InputGroupAddon>
                      <InputGroupText>{currencySymbol}</InputGroupText>
                    </InputGroupAddon>
                    <InputGroupInput
                      id="fee-amount"
                      name="amount"
                      type="number"
                      step="any"
                      min="0"
                      required
                    />
                  </InputGroup>
                </Field>
                <Field>
                  <FieldLabel>{t('admin.orders.detail.adjustment_lines.kind_field')}</FieldLabel>
                  <Select
                    items={kindOptions}
                    value={kind}
                    onValueChange={(v) => setKind(v as FeeKind)}
                  >
                    <SelectTrigger>
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      {kindOptions.map((option) => (
                        <SelectItem key={option.value} value={option.value}>
                          {option.label}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                </Field>
              </div>
              <Field>
                <FieldLabel>{t('admin.orders.detail.adjustment_lines.target_field')}</FieldLabel>
                <Select
                  items={targetOptions}
                  value={target}
                  onValueChange={(v) => setTarget(v as string)}
                >
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {targetOptions.map((option) => (
                      <SelectItem key={option.value} value={option.value}>
                        {option.label}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </Field>
            </FieldGroup>
          </DialogBody>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={mutation.isPending}>
              {mutation.isPending
                ? t('admin.actions.saving')
                : t('admin.orders.detail.adjustment_lines.add_fee')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
