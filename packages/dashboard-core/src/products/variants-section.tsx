import {
  closestCenter,
  DndContext,
  type DragEndEvent,
  KeyboardSensor,
  PointerSensor,
  useSensor,
  useSensors,
} from '@dnd-kit/core'
import {
  SortableContext,
  sortableKeyboardCoordinates,
  useSortable,
  verticalListSortingStrategy,
} from '@dnd-kit/sortable'
import { CSS } from '@dnd-kit/utilities'
import type { CurrencyCode } from '@spree/core'
import type { ProductFormValues, VariantFormValues } from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  AlertTitle,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  cn,
  DragHandle,
  Input,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from '@spree/dashboard-ui'
import {
  ImageIcon,
  ImagePlusIcon,
  PencilIcon,
  SwatchBookIcon,
  TriangleAlertIcon,
  XIcon,
} from '@spree/dashboard-ui/icons'
import { type CSSProperties, useEffect, useMemo, useState } from 'react'
import { type UseFormReturn, useFieldArray, useFormState, useWatch } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import type { PanelOptionType as OptionType } from '../api-client'
import { MediaPickerDialog } from '../components/media-picker-dialog'
import { BulkVariantsDialog } from './bulk-variants-dialog'
import {
  useFormOptionTypes as useOptionTypes,
  useFormOptionTypesByIds as useOptionTypesByIds,
  useFormOptionTypesByNames as useOptionTypesByNames,
  useFormProductType as useProductType,
} from './use-product-form-data'
import { VariantEditSheet } from './variant-edit-sheet'
import {
  generateVariantCombinations,
  optionsKey,
  pendingOrphans,
  reconcileVariants,
  type SelectedOptionType,
  variantDisplayLabel,
} from './variants-matrix'
import { VariantsOptionsBuilder } from './variants-options-builder'

interface Props {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: UseFormReturn<ProductFormValues, any, any>
  /**
   * Offer the product type's option types as empty rows when the product has
   * none of its own. New products only — a saved product's option set is
   * whatever it already has.
   */
  seedFromType?: boolean
  /** The product form's key — names the variant sheet's slot. */
  formKey?: string
  /**
   * Bumped by the page when a save succeeds or the form is discarded, which
   * settles the variants waiting to be removed. Row and sheet resets don't.
   */
  settled?: number
  /**
   * The page's save request is in flight. Holds Keep all and Remove even if a
   * refetch resets the form, which clears its submitting state.
   */
  saving?: boolean
  /**
   * Shown, not edited: every control is off, but a row still opens its
   * variant's details, read-only.
   */
  readOnly?: boolean
  /** Currencies for the variant sheet's cost — see `VariantEditSheet`. */
  currencies?: CurrencyCode[]
  defaultCurrency?: CurrencyCode
  /** Offer to add an option type. Defaults to whether the panel's client can. */
  canAddOptionTypes?: boolean
  /** Offer to add a value to an option type. Defaults to whether the panel's client can. */
  canAddOptionValues?: boolean
}

// Derive the initial selected option types from current variant rows so the
// builder picks up where the merchant left off. Names come from variant
// options; labels + ids are looked up against the global option-type registry.
function deriveSelectedFromVariants(
  variants: VariantFormValues[],
  allOptionTypes: OptionType[],
): SelectedOptionType[] {
  const namesInOrder: string[] = []
  const valuesByName = new Map<string, Set<string>>()

  variants.forEach((v) => {
    v.options.forEach((o) => {
      if (!valuesByName.has(o.name)) {
        valuesByName.set(o.name, new Set())
        namesInOrder.push(o.name)
      }
      valuesByName.get(o.name)?.add(o.value)
    })
  })

  return namesInOrder
    .map<SelectedOptionType | null>((name, idx) => {
      const ot = allOptionTypes.find((x) => x.name === name)
      if (!ot) return null
      return {
        id: ot.id,
        name: ot.name,
        label: ot.label,
        position: ot.position ?? idx,
        values: Array.from(valuesByName.get(name) ?? []).map((value) => ({
          name: value,
          label: ot.option_values?.find((ov) => ov.name === value)?.label,
        })),
      }
    })
    .filter((x): x is SelectedOptionType => x !== null)
}

// Empty rows for a product type's option types — a starting point, not state.
function seedFromProductType(
  optionTypeIds: string[],
  allOptionTypes: OptionType[],
): SelectedOptionType[] {
  return optionTypeIds
    .map<SelectedOptionType | null>((id, idx) => {
      const optionType = allOptionTypes.find((candidate) => candidate.id === id)
      if (!optionType) return null

      return {
        id: optionType.id,
        name: optionType.name,
        label: optionType.label,
        position: optionType.position ?? idx,
        values: [],
      }
    })
    .filter((entry): entry is SelectedOptionType => entry !== null)
}

export function VariantsSection({
  form,
  seedFromType = false,
  formKey = 'product',
  settled = 0,
  saving = false,
  readOnly = false,
  currencies,
  defaultCurrency,
  canAddOptionTypes,
  canAddOptionValues,
}: Props) {
  const { t } = useTranslation()
  const { data: optionTypesData } = useOptionTypes()
  const productTypeId = form.watch('product_type_id') as string | null | undefined
  const { data: productType } = useProductType(productTypeId ?? undefined)
  // Resolved by id rather than read out of the form's list of option types,
  // whose first page may not contain every one the product type references.
  const { data: typeOptionTypesData } = useOptionTypesByIds(productType?.option_type_ids)
  const typeOptionTypes = useMemo(() => typeOptionTypesData?.data ?? [], [typeOptionTypesData])
  const watchedVariants = useWatch({ control: form.control, name: 'variants' })
  // The same for the types the product's variants already use.
  const unlistedNames = useMemo(() => {
    if (!optionTypesData) return []

    const listed = new Set(optionTypesData.data.map((optionType) => optionType.name))
    const used = (watchedVariants ?? []).flatMap((variant) => variant.options.map((o) => o.name))
    return [...new Set(used)].filter((name) => !listed.has(name)).sort()
  }, [optionTypesData, watchedVariants])
  const { data: usedOptionTypesData } = useOptionTypesByNames(unlistedNames)
  const allOptionTypes = useMemo(() => {
    const byId = new Map<string, OptionType>()
    for (const optionType of [
      ...(optionTypesData?.data ?? []),
      ...(usedOptionTypesData?.data ?? []),
      ...typeOptionTypes,
    ]) {
      if (!byId.has(optionType.id)) byId.set(optionType.id, optionType)
    }
    return [...byId.values()]
  }, [optionTypesData, usedOptionTypesData, typeOptionTypes])

  const variantsArray = useFieldArray<ProductFormValues, 'variants', '_key'>({
    control: form.control,
    name: 'variants',
    keyName: '_key',
  })

  const [editingIndex, setEditingIndex] = useState<number | null>(null)
  const [pickingImagesFor, setPickingImagesFor] = useState<number | null>(null)
  const [sheetOpen, setSheetOpen] = useState(false)
  const [bulkOpen, setBulkOpen] = useState(false)
  // Variants that no longer match the selected options. They are out of the
  // form's variants, so a save removes them, unless the merchant keeps them.
  const [orphanCandidates, setOrphans] = useState<VariantFormValues[]>([])
  // biome-ignore lint/correctness/useExhaustiveDependencies: runs on each settle
  useEffect(() => {
    setOrphans([])
  }, [settled])
  // The card is read-only while a save is in flight, so nothing changes the
  // variants the save is deciding on. `saving` outlasts a form reset, which
  // clears `isSubmitting`.
  const { isSubmitting } = useFormState({ control: form.control })
  const held = isSubmitting || saving
  // The image picker is portaled out of the card, and its staged picks are
  // keyed by ids a save can replace, so a save closes it rather than holding it.
  useEffect(() => {
    if (held) setPickingImagesFor(null)
  }, [held])

  // `selected` is fully derived from the current variants array + the global
  // option-type registry. Changes flow: builder → handleOptionsChange writes
  // RHF variants → next render derives `selected` from the new variants. No
  // local state to drift out of sync.
  const derived = useMemo(
    () => deriveSelectedFromVariants(watchedVariants ?? [], allOptionTypes),
    [watchedVariants, allOptionTypes],
  )
  // A discard that resets the form puts them back, which settles them.
  const orphans = useMemo(
    () => pendingOrphans(orphanCandidates, watchedVariants ?? []),
    [orphanCandidates, watchedVariants],
  )

  // A product type's option types are *offered* as empty rows, once, when the
  // merchant picks the type on a new product. They live in local state rather
  // than being derived every render: an empty row writes no variants, so a
  // derived version would regenerate itself the moment the merchant removed it.
  // Once any row has values the variants array takes over as the source.
  const [offeredOptionTypes, setOfferedOptionTypes] = useState<SelectedOptionType[]>([])
  const [offeredForTypeId, setOfferedForTypeId] = useState<string | null>(null)

  useEffect(() => {
    // Clearing the type withdraws the offer; anything the merchant built is in
    // `derived` and unaffected.
    if (!productTypeId) {
      if (offeredForTypeId !== null) {
        setOfferedForTypeId(null)
        setOfferedOptionTypes([])
      }
      return
    }

    if (!seedFromType || productTypeId === offeredForTypeId) return
    // Only on a product the merchant hasn't started building options for.
    if (derived.length > 0) return
    // Both queries must have landed. Marking the type seeded off an empty
    // registry would offer nothing and never retry once the data arrives.
    if (!productType) return
    // Nothing to offer until the type's own option types have resolved.
    const configuredIds = productType.option_type_ids ?? []
    if (configuredIds.length > 0 && typeOptionTypes.length === 0) return

    setOfferedForTypeId(productTypeId)
    setOfferedOptionTypes(seedFromProductType(configuredIds, typeOptionTypes))
  }, [seedFromType, productTypeId, offeredForTypeId, derived.length, productType, typeOptionTypes])

  const selected = derived.length > 0 ? derived : offeredOptionTypes

  const fields = variantsArray.fields
  const hasOptionTypes = selected.length > 0
  const isSimpleProduct = !hasOptionTypes && fields.length <= 1
  // Options are being defined but none have values yet, so the only variant is
  // the option-less placeholder. Showing it as "Default variant" next to a
  // half-filled option row reads like a real row the merchant should edit.
  const awaitingOptionValues =
    hasOptionTypes && selected.every((optionType) => optionType.values.length === 0)

  const handleOptionsChange = (next: SelectedOptionType[]) => {
    // Keep the offered rows in step with the builder — including a removal,
    // which must not be undone by the seeding effect above.
    setOfferedOptionTypes(next)

    const combinations = generateVariantCombinations(next)
    const existing = form.getValues('variants') ?? []
    if (combinations.length === 0) {
      // No options selected — drop all option-bearing variants down to a
      // single default-variant row so the product remains purchasable. Keep
      // a persisted id when possible so the existing default is reused, and
      // carry stock_levels forward. The inventory grid fills any gaps for
      // locations the default doesn't already cover (find-or-create on edit).
      // Prefer the option-less default variant, which may be waiting in the
      // pending orphans after options were added, over a generated row, so
      // its id, SKU and prices survive the round trip.
      const carry = [...existing, ...orphans].find((v) => v.options.length === 0) ?? existing[0]
      const defaultRow: VariantFormValues = {
        ...(carry?.id ? { id: carry.id } : {}),
        sku: carry?.sku ?? null,
        barcode: carry?.barcode ?? null,
        cost_price: carry?.cost_price ?? null,
        cost_currency: carry?.cost_currency ?? null,
        position: 0,
        options: [],
        weight: carry?.weight ?? null,
        height: carry?.height ?? null,
        width: carry?.width ?? null,
        depth: carry?.depth ?? null,
        weight_unit: carry?.weight_unit ?? null,
        dimensions_unit: carry?.dimensions_unit ?? null,
        track_inventory: carry?.track_inventory ?? true,
        tax_category_id: carry?.tax_category_id ?? null,
        // Carried like the rest: removing the last option type must not
        // silently wipe the customs classification or the purchasing rules a
        // merchant entered on the row this collapses into.
        hs_code: carry?.hs_code ?? null,
        country_of_origin: carry?.country_of_origin ?? null,
        customs_description: carry?.customs_description ?? null,
        minimum_order_quantity: carry?.minimum_order_quantity ?? null,
        order_multiple: carry?.order_multiple ?? null,
        purchase_unit: carry?.purchase_unit ?? null,
        units_per_carton: carry?.units_per_carton ?? null,
        cartons_per_pallet: carry?.cartons_per_pallet ?? null,
        carton_weight: carry?.carton_weight ?? null,
        carton_package_type_id: carry?.carton_package_type_id ?? null,
        prices: carry?.prices ?? [],
        stock_levels: carry?.stock_levels ?? [],
      }
      form.setValue('variants', [defaultRow], { shouldDirty: true })
      setOrphans([])
      return
    }
    // Pending orphans go back in, so one whose options are selected again
    // matches its combination instead of becoming a blank row.
    const { next: nextVariants, orphaned } = reconcileVariants(
      [...existing, ...orphans],
      combinations,
    )
    form.setValue('variants', nextVariants, { shouldDirty: true })
    setOrphans(orphaned)
  }

  const handleKeepOrphans = () => {
    const existing = form.getValues('variants') ?? []
    const kept = [...existing, ...orphans].map((v, i) => ({ ...v, position: i }))
    form.setValue('variants', kept, { shouldDirty: true })
    setOrphans([])
  }

  const handleRowRemove = (index: number) => {
    // Forget a removal the form had taken back, so Keep all can't restore a
    // stale copy of the row removed here.
    setOrphans(orphans)
    variantsArray.remove(index)
    // Reindex remaining rows so position reflects array order.
    const remaining = form.getValues('variants') ?? []
    remaining.forEach((_, i) => {
      form.setValue(`variants.${i}.position`, i)
    })
  }

  const handleEditRow = (index: number) => {
    setEditingIndex(index)
    setSheetOpen(true)
  }

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 5 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  )

  const handleDragEnd = (event: DragEndEvent) => {
    if (held || readOnly) return
    const { active, over } = event
    if (!over || active.id === over.id) return
    const fromIndex = fields.findIndex((f) => f._key === active.id)
    const toIndex = fields.findIndex((f) => f._key === over.id)
    if (fromIndex === -1 || toIndex === -1) return
    variantsArray.move(fromIndex, toIndex)
    // Rewrite position to match the new order — the API uses position to
    // order the variants array and acts_as_list keys off it server-side.
    const reordered = form.getValues('variants') ?? []
    reordered.forEach((_, i) => {
      form.setValue(`variants.${i}.position`, i)
    })
  }

  return (
    <Card>
      {/* A disabled fieldset disables every control inside it at once. */}
      <fieldset disabled={held} className="contents">
        <CardHeader className="flex flex-row items-center justify-between gap-3 space-y-0">
          <CardTitle>
            <SwatchBookIcon className="size-4" />
            {t('admin.products.variants.title')}
          </CardTitle>
          {fields.length > 0 && !readOnly && (
            <Button type="button" variant="outline" size="sm" onClick={() => setBulkOpen(true)}>
              {t('admin.products.variants.bulk_edit.trigger')}
            </Button>
          )}
        </CardHeader>
        <CardContent className="flex flex-col gap-6">
          <fieldset disabled={readOnly} className="contents">
            <VariantsOptionsBuilder
              selected={selected}
              onChange={handleOptionsChange}
              optionTypes={allOptionTypes}
              canAddOptionTypes={canAddOptionTypes}
              canAddOptionValues={canAddOptionValues}
            />
          </fieldset>

          {orphans.length > 0 && (
            <Alert variant="warning">
              <TriangleAlertIcon />
              <AlertTitle>
                {t('admin.products.variants.orphan_warning', { count: orphans.length })}
              </AlertTitle>
              <AlertDescription>
                <ul className="list-disc pl-5">
                  {orphans.map((variant) => (
                    <li key={optionsKey(variant.options)}>
                      {variantDisplayLabel(
                        variant,
                        t('admin.products.variants.default_variant'),
                        allOptionTypes,
                      )}
                    </li>
                  ))}
                </ul>
                <div className="mt-2 flex items-center justify-end gap-2">
                  <Button type="button" variant="ghost" size="sm" onClick={handleKeepOrphans}>
                    {t('admin.products.variants.keep')}
                  </Button>
                  <Button
                    type="button"
                    variant="destructive"
                    size="sm"
                    onClick={() => setOrphans([])}
                  >
                    {t('admin.actions.remove')}
                  </Button>
                </div>
              </AlertDescription>
            </Alert>
          )}

          {fields.length > 0 && !awaitingOptionValues && (
            <div className="overflow-hidden rounded-lg border border-border-subtle">
              <DndContext
                sensors={sensors}
                collisionDetection={closestCenter}
                onDragEnd={handleDragEnd}
              >
                <SortableContext
                  items={fields.map((f) => f._key)}
                  strategy={verticalListSortingStrategy}
                >
                  <Table roundedTop>
                    <TableHeader>
                      <TableRow>
                        {!isSimpleProduct && !readOnly && (
                          <TableHead className="w-8" aria-label={t('admin.a11y.reorder')} />
                        )}
                        <TableHead>
                          {isSimpleProduct
                            ? t('admin.products.variants.default_variant')
                            : t('admin.products.variants.variant_label')}
                        </TableHead>
                        <TableHead>{t('admin.fields.variant.sku.label')}</TableHead>
                        <TableHead className="w-24" aria-label={t('admin.actions.actions_menu')} />
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {fields.map((field, index) => (
                        <SortableVariantRow
                          key={field._key}
                          sortableId={field._key}
                          form={form}
                          index={index}
                          isSimpleProduct={isSimpleProduct}
                          readOnly={readOnly}
                          optionTypes={allOptionTypes}
                          onEdit={() => handleEditRow(index)}
                          onRemove={() => handleRowRemove(index)}
                          onPickImages={() => setPickingImagesFor(index)}
                        />
                      ))}
                    </TableBody>
                  </Table>
                </SortableContext>
              </DndContext>
            </div>
          )}
        </CardContent>

        <BulkVariantsDialog
          form={form}
          open={bulkOpen}
          onOpenChange={setBulkOpen}
          readOnly={held}
        />

        {pickingImagesFor !== null && (
          <VariantImagesPicker
            form={form}
            variantIndex={pickingImagesFor}
            optionTypes={allOptionTypes}
            onClose={() => setPickingImagesFor(null)}
          />
        )}

        {editingIndex !== null && (
          <VariantEditSheet
            form={form}
            variantIndex={editingIndex}
            formKey={formKey}
            open={sheetOpen}
            readOnly={readOnly}
            held={held}
            currencies={currencies}
            defaultCurrency={defaultCurrency}
            onOpenChange={(o) => {
              setSheetOpen(o)
              if (!o) setEditingIndex(null)
            }}
          />
        )}
      </fieldset>
    </Card>
  )
}

interface SortableVariantRowProps {
  sortableId: string
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: UseFormReturn<ProductFormValues, any, any>
  index: number
  isSimpleProduct: boolean
  readOnly: boolean
  optionTypes: OptionType[]
  onEdit: () => void
  onRemove: () => void
  onPickImages: () => void
}

function SortableVariantRow({
  sortableId,
  form,
  index,
  isSimpleProduct,
  readOnly,
  optionTypes,
  onEdit,
  onRemove,
  onPickImages,
}: SortableVariantRowProps) {
  const { t } = useTranslation()
  const { attributes, listeners, setNodeRef, transform, transition, isDragging } = useSortable({
    id: sortableId,
  })
  const style: CSSProperties = {
    transform: CSS.Transform.toString(transform),
    transition,
  }

  const variant = form.watch(`variants.${index}`)
  if (!variant) return null

  const label = variantDisplayLabel(
    variant,
    t('admin.products.variants.default_variant'),
    optionTypes,
  )

  return (
    <TableRow
      ref={setNodeRef}
      style={style}
      className={cn(isDragging && 'relative z-10 bg-card opacity-80 shadow-lg')}
    >
      {!isSimpleProduct && !readOnly && (
        <TableCell className="w-8 touch-none p-0">
          <DragHandle attributes={attributes} listeners={listeners} />
        </TableCell>
      )}
      <TableCell className="font-medium">
        <div className="flex items-center gap-3">
          {!isSimpleProduct && (
            <VariantImageButton
              form={form}
              variantId={variant.id}
              label={label}
              disabled={readOnly}
              onPick={onPickImages}
            />
          )}
          {label}
        </div>
      </TableCell>
      <TableCell>
        <Input
          aria-label={t('admin.fields.variant.sku.label')}
          {...form.register(`variants.${index}.sku`)}
          disabled={readOnly}
        />
      </TableCell>
      <TableCell className="text-right">
        <div className="flex items-center justify-end gap-1">
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            aria-label={t('admin.products.variants.edit_row_aria', { name: label })}
            onClick={onEdit}
          >
            <PencilIcon />
          </Button>
          {!isSimpleProduct && !readOnly && (
            <Button
              type="button"
              variant="destructive-ghost"
              size="icon-sm"
              aria-label={t('admin.products.variants.remove_row_aria', { name: label })}
              onClick={onRemove}
            >
              <XIcon />
            </Button>
          )}
        </div>
      </TableCell>
    </TableRow>
  )
}

type MediaRow = NonNullable<ProductFormValues['media']>[number]

/** A media row's stable key: its id once saved, before that its upload's. */
function mediaRowKey(media: MediaRow): string | null {
  return media.id ?? media.signed_id ?? media.uploadId ?? null
}

/**
 * A variant's image: its first assigned image (in gallery
 * order) as a thumbnail, with a count when it has more, or an empty dashed
 * square. Opens the picker of the product's images. An unsaved variant has no
 * id to assign media to yet, so its square waits for the save.
 */
function VariantImageButton({
  form,
  variantId,
  label,
  disabled = false,
  onPick,
}: {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: UseFormReturn<ProductFormValues, any, any>
  variantId?: string | null
  label: string
  disabled?: boolean
  onPick: () => void
}) {
  const { t } = useTranslation()
  const media = useWatch({ control: form.control, name: 'media' }) ?? []
  const assigned = variantId ? media.filter((m) => m.variant_ids?.includes(variantId)) : []
  const first = assigned[0]
  const preview = first?.previewUrl ?? null

  const button = (
    <button
      type="button"
      // `aria-disabled` rather than `disabled`: a disabled button gets no
      // pointer events, so the tooltip saying why could never open.
      onClick={variantId ? onPick : undefined}
      disabled={disabled}
      aria-disabled={!variantId || undefined}
      aria-label={t('admin.products.variants.images_aria', { name: label })}
      className={cn(
        'relative flex size-10 shrink-0 items-center justify-center overflow-hidden rounded-md bg-card text-muted-foreground transition-colors hover:text-foreground focus-visible:shadow-field-focus aria-disabled:cursor-not-allowed aria-disabled:opacity-50 aria-disabled:hover:text-muted-foreground',
        first ? 'border border-border-card' : 'border border-border border-dashed',
      )}
    >
      {preview ? (
        <img src={preview} alt="" className="size-full object-cover" />
      ) : first ? (
        <ImageIcon className="size-4" />
      ) : (
        <ImagePlusIcon className="size-4" />
      )}
      {assigned.length > 1 && (
        <span className="absolute right-0.5 bottom-0.5 rounded bg-black/60 px-1 text-[10px] text-white tabular-nums leading-4">
          +{assigned.length - 1}
        </span>
      )}
    </button>
  )

  if (variantId) return button

  return (
    <Tooltip>
      <TooltipTrigger asChild>{button}</TooltipTrigger>
      <TooltipContent>{t('admin.products.variants.images_unsaved')}</TooltipContent>
    </Tooltip>
  )
}

/**
 * The media picker over this product's own images, with the variant's
 * current ones ticked. Done applies exactly the ticked set — the same
 * many-to-many assignment the media editor's variant pills make, seen from
 * the variant's side — and, like every product edit, saves with the product.
 */
function VariantImagesPicker({
  form,
  variantIndex,
  optionTypes,
  onClose,
}: {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: UseFormReturn<ProductFormValues, any, any>
  variantIndex: number
  optionTypes: OptionType[]
  onClose: () => void
}) {
  const { t } = useTranslation()
  const variant = form.getValues(`variants.${variantIndex}`)
  const variantId = variant?.id
  if (!variant || !variantId) return null

  const label = variantDisplayLabel(
    variant,
    t('admin.products.variants.default_variant'),
    optionTypes,
  )
  const rows = form.getValues('media') ?? []
  const options = rows.flatMap((m) => {
    const key = mediaRowKey(m)
    if (!key) return []
    return [
      {
        id: key,
        alt: m.alt,
        filename: m.filename,
        media_type: m.media_type,
        small_url: m.previewUrl ?? null,
      },
    ]
  })
  const assigned = new Set(
    rows.filter((m) => m.variant_ids?.includes(variantId)).flatMap((m) => mediaRowKey(m) ?? []),
  )
  const initialSelection = options.filter((option) => assigned.has(option.id))

  return (
    <MediaPickerDialog
      open
      onOpenChange={(open) => !open && onClose()}
      // Keyed on the files and their alt text, so a file added or renamed
      // since the last opening shows up rather than a cached copy.
      queryKey={`variant-images-${variantId}-${options.map((o) => `${o.id}:${o.alt ?? ''}`).join(',')}`}
      // Local, so the list is the form's — including files added this session.
      search={async (query) => ({
        data: query
          ? options.filter((o) =>
              `${o.alt ?? ''} ${o.filename ?? ''}`.toLowerCase().includes(query.toLowerCase()),
            )
          : options,
      })}
      initialSelection={initialSelection}
      allowEmptyConfirm
      browseControls={false}
      // Listed in the Media card's order, so the first ticked is the one the
      // variant row shows; the badge says which, live.
      firstSelectedBadge={t('admin.products.variants.thumbnail_badge')}
      title={t('admin.products.variants.images_title', { name: label })}
      description={t('admin.products.variants.images_description')}
      confirmLabel={t('admin.actions.done')}
      onConfirm={(picked) => {
        const ticked = new Set(picked.map((media) => media.id))
        const next = (form.getValues('media') ?? []).map((m) => {
          const ids = new Set(m.variant_ids ?? [])
          const key = mediaRowKey(m)
          if (key && ticked.has(key)) ids.add(variantId)
          else ids.delete(variantId)
          return { ...m, variant_ids: [...ids] }
        })
        form.setValue('media', next, { shouldDirty: true })
        onClose()
      }}
    />
  )
}
