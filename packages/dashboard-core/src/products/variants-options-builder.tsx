import type { OptionTypeKind } from '@spree/core'
import {
  Badge,
  Button,
  Field,
  FieldDescription,
  FieldLabel,
  Input,
  Item,
  ItemActions,
  ItemContent,
  ItemTitle,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
  toastManager,
} from '@spree/dashboard-ui'
import { CheckIcon, PencilIcon, PlusIcon, StoreIcon, XIcon } from '@spree/dashboard-ui/icons'
import { useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  getApiClient,
  type PanelOptionType as OptionType,
  type PanelOptionValue as OptionValue,
} from '../api-client'
import { useCreateOptionType, useCreateOptionValue } from './use-product-form-data'
import { autoExpandIndex, type SelectedOptionType } from './variants-matrix'

interface Props {
  selected: SelectedOptionType[]
  onChange: (next: SelectedOptionType[]) => void
  /**
   * Every option type the builder may show: the form's page of them, plus
   * those the product and its product type use past that page.
   */
  optionTypes: OptionType[]
  /** Offer to add an option type. Defaults to whether the panel's client can. */
  canAddOptionTypes?: boolean
  /** Offer to add a value to an option type. Defaults to whether the panel's client can. */
  canAddOptionValues?: boolean
}

// The options builder lets the merchant choose option types + values that
// drive the variants matrix. It DOES NOT mutate the product itself — it
// only updates the local `selected` state. The matrix component owns the
// reconcile step that turns this state into RHF variant rows.
export function VariantsOptionsBuilder({
  selected,
  onChange,
  optionTypes: allOptionTypes,
  canAddOptionTypes,
  canAddOptionValues,
}: Props) {
  const { t } = useTranslation()
  const client = getApiClient()
  const canAddTypes = (canAddOptionTypes ?? true) && Boolean(client.optionTypes?.create)
  const canAddValues =
    (canAddOptionValues ?? true) && Boolean(client.optionTypes?.optionValues?.create)

  const [editingIndex, setEditingIndex] = useState<number | null>(null)
  const [isAdding, setIsAdding] = useState(false)

  // A row with no values yet is one the merchant still has to act on — the
  // product type seeds exactly that. Open the first one so the values picker
  // is in front of them instead of hidden behind a click. Only while nothing
  // else is being edited, so it never steals focus mid-interaction.
  //
  // It is an offer they can decline: without tracking the dismissal, cancelling
  // reopens the row on the next render (it is still empty, so it qualifies
  // again) and its remove action stays unreachable.
  // A set, not one id: a type seeding two option types produces two empty rows,
  // and declining the second must not re-open the first.
  const [dismissedAutoExpand, setDismissedAutoExpand] = useState<ReadonlySet<string>>(new Set())
  const offeredIndex = autoExpandIndex(selected, dismissedAutoExpand)
  const expandedIndex = editingIndex ?? (isAdding || offeredIndex < 0 ? null : offeredIndex)

  const selectedIds = new Set(selected.map((s) => s.id))
  const availableTypes = allOptionTypes.filter((ot) => !selectedIds.has(ot.id))

  const removeAt = (index: number) => {
    // Drop the dismissal with the row, so re-adding the same option type gets
    // a fresh offer rather than inheriting a stale one.
    const removed = selected[index]
    if (removed) {
      setDismissedAutoExpand((prev) => {
        if (!prev.has(removed.id)) return prev

        const next = new Set(prev)
        next.delete(removed.id)
        return next
      })
    }
    onChange(selected.filter((_, i) => i !== index))
  }

  const upsertAt = (index: number | null, next: SelectedOptionType) => {
    // Creating a type whose name is taken answers the existing type, which
    // may already be a row: update that row rather than adding a second.
    const at = index ?? selected.findIndex((s) => s.id === next.id)
    if (at < 0) {
      onChange([...selected, { ...next, position: selected.length }])
    } else {
      onChange(selected.map((s, i) => (i === at ? { ...next, position: s.position } : s)))
    }
    setEditingIndex(null)
    setIsAdding(false)
  }

  return (
    <div className="flex flex-col gap-3">
      {selected.length > 0 && (
        <ul className="flex flex-col gap-2">
          {selected.map((ot, i) => {
            const optionType = allOptionTypes.find((t) => t.id === ot.id)
            const isEditing = expandedIndex === i
            if (isEditing && optionType) {
              return (
                <Item
                  variant="outline"
                  render={<li />}
                  key={ot.id}
                  className="flex-col items-stretch border-border-subtle"
                >
                  <OptionPicker
                    optionType={optionType}
                    canAddValues={canAddValues}
                    initialValues={ot.values}
                    onCancel={() => {
                      setEditingIndex(null)
                      if (ot.values.length === 0) {
                        setDismissedAutoExpand((prev) => new Set(prev).add(ot.id))
                      }
                    }}
                    onSave={(values) =>
                      upsertAt(i, {
                        id: optionType.id,
                        name: optionType.name,
                        label: optionType.label,
                        position: ot.position,
                        values,
                      })
                    }
                  />
                </Item>
              )
            }
            return (
              <Item key={ot.id} variant="outline" render={<li />} className="border-border-subtle">
                <ItemContent className="min-w-0">
                  <ItemTitle>
                    {ot.label}
                    {optionType?.created_by_type === 'seller' && <AddedBySellerMarker />}
                  </ItemTitle>
                  <div className="flex flex-wrap gap-1">
                    {ot.values.map((v) => (
                      <Badge key={v.name} variant="secondary">
                        {v.label ?? v.name}
                        {optionType?.option_values?.find((value) => value.name === v.name)
                          ?.created_by_type === 'seller' && <AddedBySellerMarker compact />}
                      </Badge>
                    ))}
                  </div>
                </ItemContent>
                <ItemActions>
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon-sm"
                    aria-label={t('admin.actions.edit')}
                    onClick={() => setEditingIndex(i)}
                  >
                    <PencilIcon />
                  </Button>
                  <Button
                    type="button"
                    variant="destructive-ghost"
                    size="icon-sm"
                    aria-label={t('admin.actions.remove')}
                    onClick={() => removeAt(i)}
                  >
                    <XIcon />
                  </Button>
                </ItemActions>
              </Item>
            )
          })}
        </ul>
      )}

      {isAdding ? (
        <Item variant="outline" className="flex-col items-stretch border-border-subtle">
          <AddOptionForm
            selected={selected}
            availableTypes={availableTypes}
            allOptionTypes={allOptionTypes}
            canAddTypes={canAddTypes}
            canAddValues={canAddValues}
            onCancel={() => setIsAdding(false)}
            onSave={(payload) => upsertAt(null, payload)}
          />
        </Item>
      ) : (
        <div>
          <Button type="button" variant="outline" size="sm" onClick={() => setIsAdding(true)}>
            <PlusIcon />
            {t('admin.products.variants.add_option')}
          </Button>
        </div>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------------
// Add-option form: picks an option type (or creates a new one), then values
// ---------------------------------------------------------------------------

interface AddOptionFormProps {
  selected: SelectedOptionType[]
  availableTypes: OptionType[]
  allOptionTypes: OptionType[]
  canAddTypes: boolean
  canAddValues: boolean
  onSave: (payload: SelectedOptionType) => void
  onCancel: () => void
}

function AddOptionForm({
  selected,
  availableTypes,
  allOptionTypes,
  canAddTypes,
  canAddValues,
  onSave,
  onCancel,
}: AddOptionFormProps) {
  const { t } = useTranslation()
  const [pickedTypeId, setPickedTypeId] = useState<string>('')
  // The type the server returned, for when no loaded list holds it yet.
  const [createdType, setCreatedType] = useState<OptionType | null>(null)
  const [creatingType, setCreatingType] = useState(false)
  const createOptionType = useCreateOptionType()

  const picked =
    allOptionTypes.find((ot) => ot.id === pickedTypeId) ??
    (createdType?.id === pickedTypeId ? createdType : undefined)

  if (creatingType) {
    return (
      <CreateOptionTypeInline
        onCancel={() => setCreatingType(false)}
        onCreated={(created) => {
          setCreatedType(created)
          setPickedTypeId(created.id)
          setCreatingType(false)
        }}
        isPending={createOptionType.isPending}
        createMutation={createOptionType.mutateAsync}
      />
    )
  }

  if (!picked) {
    return (
      <div className="flex flex-col gap-3">
        <Field>
          <FieldLabel>{t('admin.products.variants.option_type_label')}</FieldLabel>
          <Select value={pickedTypeId} onValueChange={setPickedTypeId}>
            <SelectTrigger className="w-full">
              <SelectValue placeholder={t('admin.products.variants.option_type_placeholder')}>
                {(v) =>
                  availableTypes.find((ot) => ot.id === v)?.label ??
                  t('admin.products.variants.option_type_placeholder')
                }
              </SelectValue>
            </SelectTrigger>
            <SelectContent>
              {availableTypes.map((ot) => (
                <SelectItem key={ot.id} value={ot.id}>
                  {ot.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </Field>
        <div className="flex items-center justify-end gap-2">
          {/* A seller adds one only when the marketplace allows it
              (docs/plans/6.2-seller-permissions.md). */}
          {canAddTypes && (
            <Button
              type="button"
              variant="ghost"
              size="sm"
              className="mr-auto"
              onClick={() => setCreatingType(true)}
            >
              <PlusIcon />
              {t('admin.products.variants.create_option_type')}
            </Button>
          )}
          <Button type="button" variant="outline" size="sm" onClick={onCancel}>
            {t('admin.actions.cancel')}
          </Button>
        </div>
      </div>
    )
  }

  return (
    <OptionPicker
      optionType={picked}
      canAddValues={canAddValues}
      // A created type whose name was taken may already be a row: keep its values.
      initialValues={selected.find((row) => row.id === picked.id)?.values ?? []}
      onCancel={onCancel}
      onSave={(values) =>
        onSave({
          id: picked.id,
          name: picked.name,
          label: picked.label,
          position: 0, // overridden by parent on append
          values,
        })
      }
    />
  )
}

// ---------------------------------------------------------------------------
// Option-type picker + values multi-select with inline value creation
// ---------------------------------------------------------------------------

interface OptionPickerProps {
  optionType: OptionType
  canAddValues: boolean
  initialValues: { name: string; label?: string }[]
  onSave: (values: { name: string; label?: string }[]) => void
  onCancel: () => void
}

function OptionPicker({
  optionType,
  canAddValues,
  initialValues,
  onSave,
  onCancel,
}: OptionPickerProps) {
  const { t } = useTranslation()
  const createOptionValue = useCreateOptionValue(optionType.id)
  const [pickedNames, setPickedNames] = useState<Set<string>>(
    () => new Set(initialValues.map((v) => v.name)),
  )
  const [creatingValue, setCreatingValue] = useState(false)
  // Values the server returned, for when no loaded list holds the type yet.
  const [addedValues, setAddedValues] = useState<OptionValue[]>([])
  const available = useMemo(() => {
    const values = optionType.option_values ?? []
    const known = new Set(values.map((value) => value.id))
    return [...values, ...addedValues.filter((value) => !known.has(value.id))]
  }, [optionType.option_values, addedValues])

  const toggle = (name: string) => {
    setPickedNames((prev) => {
      const next = new Set(prev)
      if (next.has(name)) next.delete(name)
      else next.add(name)
      return next
    })
  }

  const handleSave = () => {
    const ordered = available.filter((v) => pickedNames.has(v.name))
    onSave(ordered.map((v) => ({ name: v.name, label: v.label })))
  }

  const handleCreateValue = async (params: { label: string; name?: string }) => {
    try {
      const created = await createOptionValue.mutateAsync(params)
      setAddedValues((prev) => [...prev, created])
      setPickedNames((prev) => new Set(prev).add(created.name))
      setCreatingValue(false)
    } catch (err) {
      const message =
        err instanceof Error
          ? err.message
          : t('admin.products.variants.errors.failed_to_create_value')
      toastManager.add({ type: 'error', title: message })
    }
  }

  if (creatingValue) {
    return (
      <CreateOptionValueInline
        onCancel={() => setCreatingValue(false)}
        onCreate={handleCreateValue}
        isPending={createOptionValue.isPending}
      />
    )
  }

  return (
    <div className="flex flex-col gap-3">
      <div className="flex items-center justify-between">
        <div className="text-base font-medium">{optionType.label}</div>
      </div>
      <div className="flex flex-wrap gap-2">
        {available.map((v) => {
          const isPicked = pickedNames.has(v.name)
          return (
            <button
              key={v.id}
              type="button"
              onClick={() => toggle(v.name)}
              aria-pressed={isPicked}
              className={`inline-flex items-center gap-1.5 rounded-full border px-3 py-1 text-xs transition-colors ${
                isPicked
                  ? 'border-primary bg-primary text-primary-foreground'
                  : 'border-border bg-background hover:bg-accent'
              }`}
            >
              {isPicked && <CheckIcon className="size-3" />}
              {v.label || v.name}
            </button>
          )
        })}
        {canAddValues && (
          <button
            type="button"
            onClick={() => setCreatingValue(true)}
            className="inline-flex items-center gap-1.5 rounded-full border border-dashed border-border bg-background px-3 py-1 text-xs hover:bg-accent"
          >
            <PlusIcon className="size-3" />
            {t('admin.products.variants.create_value')}
          </button>
        )}
      </div>
      <div className="flex items-center justify-end gap-2">
        <Button type="button" variant="outline" size="sm" onClick={onCancel}>
          {t('admin.actions.cancel')}
        </Button>
        <Button type="button" size="sm" onClick={handleSave} disabled={pickedNames.size === 0}>
          {t('admin.actions.done')}
        </Button>
      </div>
    </div>
  )
}

// ---------------------------------------------------------------------------
// Inline: create a new option type
// ---------------------------------------------------------------------------

interface CreateOptionTypeInlineProps {
  onCancel: () => void
  onCreated: (optionType: OptionType) => void
  isPending: boolean
  createMutation: (params: {
    label: string
    name?: string
    kind?: OptionTypeKind
  }) => Promise<OptionType>
}

function CreateOptionTypeInline({
  onCancel,
  onCreated,
  isPending,
  createMutation,
}: CreateOptionTypeInlineProps) {
  const { t } = useTranslation()
  const [label, setLabel] = useState('')
  const [name, setName] = useState('')

  const submit = async () => {
    if (!label.trim()) return
    try {
      // The server makes the name from the label unless one was typed.
      const created = await createMutation({
        label: label.trim(),
        name: name.trim() || undefined,
        kind: 'dropdown',
      })
      onCreated(created)
    } catch (err) {
      const message =
        err instanceof Error
          ? err.message
          : t('admin.products.variants.errors.failed_to_create_option_type')
      toastManager.add({ type: 'error', title: message })
    }
  }

  return (
    <div className="flex flex-col gap-3">
      <div className="text-base font-medium">
        {t('admin.products.variants.create_option_type_title')}
      </div>
      <Field>
        <FieldLabel htmlFor="new-option-type-label">
          {t('admin.fields.option_type.label.label')}
        </FieldLabel>
        <Input
          id="new-option-type-label"
          value={label}
          onChange={(e) => setLabel(e.target.value)}
          placeholder={t('admin.fields.option_type.label.placeholder')}
        />
      </Field>
      <Field>
        <FieldLabel htmlFor="new-option-type-name">
          {t('admin.fields.option_type.name.label')}
        </FieldLabel>
        <Input
          id="new-option-type-name"
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder={t('admin.fields.option_type.name.placeholder')}
        />
        <FieldDescription>{t('admin.products.variants.name_help')}</FieldDescription>
      </Field>
      <div className="flex items-center justify-end gap-2">
        <Button type="button" variant="outline" size="sm" onClick={onCancel} disabled={isPending}>
          {t('admin.actions.cancel')}
        </Button>
        <Button type="button" size="sm" onClick={submit} disabled={isPending || !label.trim()}>
          {isPending ? t('admin.actions.creating') : t('admin.actions.create')}
        </Button>
      </div>
    </div>
  )
}

// ---------------------------------------------------------------------------
// Inline: create a new option value on the picked option type
// ---------------------------------------------------------------------------

interface CreateOptionValueInlineProps {
  onCancel: () => void
  onCreate: (params: { label: string; name?: string }) => Promise<void>
  isPending: boolean
}

function CreateOptionValueInline({ onCancel, onCreate, isPending }: CreateOptionValueInlineProps) {
  const { t } = useTranslation()
  const [label, setLabel] = useState('')
  const [name, setName] = useState('')

  const submit = async () => {
    if (!label.trim()) return
    await onCreate({ label: label.trim(), name: name.trim() || undefined })
  }

  return (
    <div className="flex flex-col gap-3">
      <div className="text-base font-medium">{t('admin.products.variants.create_value_title')}</div>
      <Field>
        <FieldLabel htmlFor="new-option-value-label">
          {t('admin.fields.option_value.label.label')}
        </FieldLabel>
        <Input
          id="new-option-value-label"
          value={label}
          onChange={(e) => setLabel(e.target.value)}
          placeholder={t('admin.fields.option_value.label.placeholder')}
        />
      </Field>
      <Field>
        <FieldLabel htmlFor="new-option-value-name">
          {t('admin.fields.option_value.name.label')}
        </FieldLabel>
        <Input
          id="new-option-value-name"
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder={t('admin.fields.option_value.name.placeholder')}
        />
        <FieldDescription>{t('admin.products.variants.name_help')}</FieldDescription>
      </Field>
      <div className="flex items-center justify-end gap-2">
        <Button type="button" variant="outline" size="sm" onClick={onCancel} disabled={isPending}>
          {t('admin.actions.cancel')}
        </Button>
        <Button type="button" size="sm" onClick={submit} disabled={isPending || !label.trim()}>
          {isPending ? t('admin.actions.creating') : t('admin.actions.create')}
        </Button>
      </div>
    </div>
  )
}

// ---------------------------------------------------------------------------
// Marks an option a seller added, which the Admin API alone reports. Staff
// check it while reviewing the product, before a value reaches the filters.
// ---------------------------------------------------------------------------

function AddedBySellerMarker({ compact = false }: { compact?: boolean }) {
  const { t } = useTranslation()
  const label = t('admin.products.variants.added_by_seller')

  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <button type="button" className="cursor-help rounded-sm" aria-label={label}>
          {compact ? (
            <StoreIcon className="size-3 text-warning" />
          ) : (
            <Badge variant="warning">{label}</Badge>
          )}
        </button>
      </TooltipTrigger>
      <TooltipContent>{t('admin.products.variants.added_by_seller_help')}</TooltipContent>
    </Tooltip>
  )
}
