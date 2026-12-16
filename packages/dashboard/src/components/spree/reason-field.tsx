import { Subject, usePermissions } from '@spree/dashboard-core'
import {
  Combobox,
  ComboboxButtonTrigger,
  ComboboxContent,
  ComboboxEmpty,
  ComboboxItem,
  ComboboxList,
  ComboboxSearch,
  ComboboxTriggerPlaceholder,
  Field,
  FieldLabel,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@spree/dashboard-ui'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { type ReasonKind, useCreateReason, useReasons } from '../../hooks/use-reasons'

const SUBJECTS: Record<ReasonKind, string> = {
  'return-reasons': Subject.ReturnReason,
  'claim-reasons': Subject.ClaimReason,
  'refund-reasons': Subject.RefundReason,
  'order-cancellation-reasons': Subject.OrderCancellationReason,
  'tax-exemption-reasons': Subject.TaxExemptionReason,
}

type ReasonOption = { id: string; name: string; isNew?: boolean }

/**
 * Reason dropdown, shared by every surface that records why something
 * happened. Optional by design — the API accepts a record without a reason,
 * and a merchant mid-return should not be blocked because nobody has curated
 * the list yet. Inactive reasons are excluded so retired vocabulary stops
 * appearing on new records.
 *
 * With no `emptyOptionLabel` the field hides itself when the vocabulary is
 * empty, which suits a form that has other fields to fall back on. Passing one
 * keeps the field visible with an explicit "none" choice at the top, for a
 * surface where the reason is the point and its absence has to be sayable.
 *
 * `creatable` turns it into a search where staff may type any reason: one the
 * list does not have yet is added to it, for those allowed to add reasons.
 */
export function ReasonField({
  kind,
  value,
  onChange,
  label,
  emptyOptionLabel,
  creatable = false,
}: {
  kind: ReasonKind
  value: string
  onChange: (value: string) => void
  label?: string
  emptyOptionLabel?: string
  creatable?: boolean
}) {
  const { t } = useTranslation()
  const { data } = useReasons(kind)
  const { permissions } = usePermissions()
  const canCreate = creatable && permissions.can('create', SUBJECTS[kind])

  // Filtered in memory rather than through the query so this shares the
  // settings page's cache entry — the lists are a handful of rows.
  const reasons = (data?.data ?? []).filter((reason) => reason.active)
  if (canCreate) {
    return (
      <CreatableReasonField
        kind={kind}
        reasons={reasons}
        takenNames={(data?.data ?? []).map((reason) => reason.name)}
        value={value}
        onChange={onChange}
        label={label}
      />
    )
  }
  if (reasons.length === 0 && emptyOptionLabel === undefined) return null

  // Base UI's <Select> needs `items` to resolve the trigger label; without it
  // the closed trigger renders the raw id (see packages/AGENTS.md).
  const options = [
    ...(emptyOptionLabel === undefined ? [] : [{ value: '', label: emptyOptionLabel }]),
    ...reasons.map((reason) => ({ value: reason.id, label: reason.name })),
  ]

  return (
    <Field>
      <FieldLabel htmlFor={`reason-${kind}`}>
        {label ?? t('admin.pages.orders.detail.returns.reason')}
      </FieldLabel>
      <Select items={options} value={value} onValueChange={(next) => onChange(next ?? '')}>
        <SelectTrigger id={`reason-${kind}`}>
          {/* An explicit empty choice IS the label for "none", so it must show
              rather than fall through to the placeholder Base UI renders for
              an unset value. */}
          <SelectValue placeholder={emptyOptionLabel ?? t('admin.common.select_placeholder')} />
        </SelectTrigger>
        <SelectContent>
          {options.map((option) => (
            <SelectItem key={option.value} value={option.value}>
              {option.label}
            </SelectItem>
          ))}
        </SelectContent>
      </Select>
    </Field>
  )
}

function CreatableReasonField({
  kind,
  reasons,
  takenNames,
  value,
  onChange,
  label,
}: {
  kind: ReasonKind
  reasons: ReasonOption[]
  /** Every reason's name, inactive ones too: the store refuses a second reason by the same name. */
  takenNames: string[]
  value: string
  onChange: (value: string) => void
  label?: string
}) {
  const { t } = useTranslation()
  const [typed, setTyped] = useState('')
  // Shown until the refreshed list brings the new reason in.
  const [created, setCreated] = useState<ReasonOption | null>(null)
  const createReason = useCreateReason(kind)

  const name = typed.trim()
  const known = takenNames.some((taken) => taken.toLowerCase() === name.toLowerCase())
  const items: ReasonOption[] =
    name && !known ? [...reasons, { id: '', name, isNew: true }] : reasons
  const selected =
    reasons.find((reason) => reason.id === value) ?? (created?.id === value ? created : null)

  async function choose(option: ReasonOption | null) {
    if (!option?.isNew) {
      onChange(option?.id ?? '')
      return
    }
    try {
      const reason = await createReason.mutateAsync({ name: option.name, active: true })
      setCreated({ id: reason.id, name: reason.name })
      onChange(reason.id)
    } catch {
      // The mutation already told staff why the reason was not added.
    }
  }

  return (
    <Field>
      <FieldLabel htmlFor={`reason-${kind}`}>
        {label ?? t('admin.pages.orders.detail.returns.reason')}
      </FieldLabel>
      <Combobox
        items={items}
        value={selected}
        onValueChange={(option: ReasonOption | null) => void choose(option)}
        onInputValueChange={(input: string) => setTyped(input)}
        itemToStringLabel={(option: ReasonOption | null) => option?.name ?? ''}
        itemToStringValue={(option: ReasonOption | null) => option?.id || option?.name || ''}
        isItemEqualToValue={(a: ReasonOption, b: ReasonOption) =>
          a.id === b.id && a.name === b.name
        }
        disabled={createReason.isPending}
      >
        <ComboboxButtonTrigger id={`reason-${kind}`}>
          {selected ? (
            <span className="truncate">{selected.name}</span>
          ) : (
            <ComboboxTriggerPlaceholder>
              {t('admin.components.reason_field.placeholder')}
            </ComboboxTriggerPlaceholder>
          )}
        </ComboboxButtonTrigger>
        <ComboboxContent>
          <ComboboxSearch placeholder={t('admin.components.reason_field.search_placeholder')} />
          <ComboboxEmpty>{t('admin.components.reason_field.empty')}</ComboboxEmpty>
          <ComboboxList>
            {(option: ReasonOption) => (
              <ComboboxItem key={option.id || `new:${option.name}`} value={option}>
                {option.isNew
                  ? t('admin.components.reason_field.create_option', { name: option.name })
                  : option.name}
              </ComboboxItem>
            )}
          </ComboboxList>
        </ComboboxContent>
      </Combobox>
    </Field>
  )
}
