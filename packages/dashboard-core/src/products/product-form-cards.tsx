import {
  DndContext,
  type DragEndEvent,
  KeyboardSensor,
  PointerSensor,
  useSensor,
  useSensors,
} from '@dnd-kit/core'
import {
  rectSortingStrategy,
  SortableContext,
  sortableKeyboardCoordinates,
  useSortable,
} from '@dnd-kit/sortable'
import { CSS } from '@dnd-kit/utilities'
import { type CurrencyCode, PRODUCT_MARKET_AVAILABILITIES, randomUUID } from '@spree/core'
import type { MediaType, ProductFormValues } from '@spree/dashboard-core'
import {
  getApiClient,
  MarketMultiCombobox,
  MediaPickerDialog,
  mediaPickerListParams,
  parseVideoUrl,
  ResourceMultiAutocomplete,
  Slot,
  TagCombobox,
  useFileUpload,
  useOptionalStore,
} from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  Button,
  Card,
  CardAction,
  CardContent,
  CardHeader,
  CardSection,
  CardSections,
  CardTitle,
  Checkbox,
  ContextMenu,
  ContextMenuContent,
  ContextMenuItem,
  ContextMenuSeparator,
  ContextMenuTrigger,
  CurrencyLabel,
  cn,
  DragHandle,
  dropAreaClassName,
  Field,
  FieldError,
  FieldLabel,
  Input,
  Item,
  RichTextEditor,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  StatusCard as SharedStatusCard,
  Skeleton,
  Switch,
  Textarea,
  toastManager,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BanknoteIcon,
  DownloadIcon,
  FilmIcon,
  ImageIcon,
  ImagePlusIcon,
  InfoIcon,
  LibraryIcon,
  Loader2Icon,
  PencilIcon,
  PlayIcon,
  TrashIcon,
  WarehouseIcon,
} from '@spree/dashboard-ui/icons'
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  type Control,
  Controller,
  type UseFormReturn,
  useFormState,
  useWatch,
} from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { AddVideoDialog } from './add-video-dialog'
import { InventorySection } from './inventory-section'
import { MediaEditSheet } from './media-edit-sheet'
import { ProductBulkPriceEditor } from './product-bulk-price-editor'
import { variantTaxCategoryDiffersFromProduct } from './product-form-mapping'
import {
  ASSIGNABLE_PRODUCT_STATUSES,
  type MediaFormValues,
  type VariantFormValues,
} from './product-schema'
import type {
  PanelMedia as Media,
  PanelProduct as Product,
  PanelVariant as Variant,
} from './product-types'
import {
  categoryAutocompleteProps,
  collectionAutocompleteProps,
  useFormCategories as useCategories,
  useFormCollections as useCollections,
  useFormDeliveryProfiles as useDeliveryProfiles,
  useFormMarkets as useMarkets,
  useFormOptionTypesByIds as useOptionTypesByIds,
  useFormProductType as useProductType,
  useFormProductTypes as useProductTypes,
  useFormTaxCategories as useTaxCategories,
} from './use-product-form-data'
import { VariantsSection } from './variants-section'

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type FormCardProps = { form: UseFormReturn<ProductFormValues, any, any> }

// ---------------------------------------------------------------------------
// General
// ---------------------------------------------------------------------------

/**
 * The description editor a panel supplies.
 *
 * The operator's dashboard passes its media-aware editor, so a merchant can
 * embed a file from the library. A seller has no library to embed from, so
 * they get the plain editor — which is the default, keeping the card usable
 * without the injection.
 */
export type RichTextEditorComponent = React.ComponentType<{
  id?: string
  ariaLabel?: string
  value?: string
  onChange: (value: string) => void
  placeholder?: string
}>

export function GeneralCard({
  form,
  descriptionEditor: DescriptionEditor = RichTextEditor,
}: FormCardProps & { descriptionEditor?: RichTextEditorComponent }) {
  const { t } = useTranslation()
  const { errors } = form.formState
  return (
    <Card>
      <CardContent className="flex flex-col gap-4">
        <Field>
          <FieldLabel htmlFor="product-name">{t('admin.fields.name.label')}</FieldLabel>
          <Input
            id="product-name"
            placeholder={t('admin.fields.product.name.placeholder')}
            aria-invalid={!!errors.name || undefined}
            {...form.register('name')}
          />
          <FieldError errors={[errors.name]} />
        </Field>
        <Field>
          <FieldLabel htmlFor="product-description">
            {t('admin.fields.description.label')}
          </FieldLabel>
          <Controller
            name="description"
            control={form.control}
            render={({ field }) => (
              <DescriptionEditor
                id="product-description"
                ariaLabel={t('admin.fields.description.label')}
                value={field.value}
                onChange={field.onChange}
                placeholder={t('admin.fields.product.description.placeholder')}
              />
            )}
          />
        </Field>
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------------------
// Variants (just a passthrough so the page composition reads top-down)
// ---------------------------------------------------------------------------

export function VariantsCard({
  form,
  seedFromType,
  formKey = 'product',
  settled,
  saving,
  currencies,
  defaultCurrency,
  canAddOptionTypes,
  canAddOptionValues,
}: FormCardProps & {
  seedFromType?: boolean
  formKey?: string
  settled?: number
  saving?: boolean
  /** A panel with no store context supplies these itself, as for `PricesCard`. */
  currencies?: CurrencyCode[]
  defaultCurrency?: CurrencyCode
  /** Offer to add an option type. Defaults to whether the panel's client can. */
  canAddOptionTypes?: boolean
  /** Offer to add a value to an option type. Defaults to whether the panel's client can. */
  canAddOptionValues?: boolean
}) {
  return (
    <VariantsSection
      form={form}
      seedFromType={seedFromType}
      formKey={formKey}
      settled={settled}
      saving={saving}
      currencies={currencies}
      defaultCurrency={defaultCurrency}
      canAddOptionTypes={canAddOptionTypes}
      canAddOptionValues={canAddOptionValues}
    />
  )
}

// ---------------------------------------------------------------------------
// Prices — inline form-backed editor. Mirrors InventoryCard: a Card around a
// section that reads/writes form state directly. Save rides the parent
// product form's Save button; no modal, no snapshot, no separate
// save/discard. Currency switching is a view-only change because the form
// already holds every currency's prices for every variant.
// ---------------------------------------------------------------------------

export function PricesCard({
  form,
  currencies: currenciesProp,
  defaultCurrency: defaultCurrencyProp,
}: FormCardProps & {
  /** @deprecated No longer shown: the page already names the product. Removed in 6.5. */
  productName?: string
  /**
   * A panel with no store context supplies these itself. The operator's has a
   * StoreProvider; a seller's tenant is a seller and the store is derived
   * server-side, so it passes the currencies its profile reports.
   */
  currencies?: CurrencyCode[]
  defaultCurrency?: CurrencyCode
}) {
  const { t } = useTranslation()
  const store = useOptionalStore()
  const currencies = currenciesProp ?? store?.currencies ?? []
  const defaultCurrency = defaultCurrencyProp ?? store?.defaultCurrency ?? 'USD'
  // Not `useState(defaultCurrency)` alone: the store (or the seller's profile)
  // arrives after the first render, so a state seeded from the fallback would
  // stick and price everything in the wrong currency.
  const [selectedCurrency, setCurrency] = useState<CurrencyCode | null>(null)
  const currency = selectedCurrency ?? defaultCurrency

  // Until the real default arrives there is no currency to price in, and an
  // amount typed against the `USD` fallback would be saved under it — the
  // header then flips to the true currency while the wrong row rides along.
  const currencyResolved = Boolean(defaultCurrencyProp ?? store?.defaultCurrency)

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <BanknoteIcon className="size-4" />
          {t('admin.common.prices')}
        </SectionTitle>
        {currencies.length > 1 && (
          <SectionActions>
            <Select
              value={currency}
              onValueChange={(next) =>
                setCurrency(currencies.find((code) => code === next) ?? null)
              }
            >
              <SelectTrigger size="sm" className="w-28">
                <SelectValue>{(code: CurrencyCode) => <CurrencyLabel code={code} />}</SelectValue>
              </SelectTrigger>
              <SelectContent>
                {currencies.map((c) => (
                  <SelectItem key={c} value={c}>
                    <CurrencyLabel code={c} />
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </SectionActions>
        )}
      </SectionHeader>
      <Card className="overflow-hidden">
        {currencyResolved ? (
          <ProductBulkPriceEditor form={form} currency={currency} />
        ) : (
          <Skeleton className="m-5 h-16" />
        )}
      </Card>
    </Section>
  )
}

// ---------------------------------------------------------------------------
// Media — edit-only. On create, render a "save first" empty state so the
// merchant sees where uploads will go but can't trigger them.
// ---------------------------------------------------------------------------

/**
 * A media entry appended to the gallery without an upload: a `signed_id` from
 * a finished upload, a library `source_media_id`, or an external video link.
 * `previewUrl` is what the tile shows until the product is saved.
 */
export type NewMediaEntry = Omit<MediaFormValues, 'position' | 'uploadId'>

interface PendingUpload {
  id: string
  file: File
  preview: string
  progress: 'uploading' | 'attaching' | 'done' | 'error'
}

// What the gallery accepts. `accept` on the file input only constrains the OS
// picker — a drop bypasses it entirely, so handleDrop filters against the same
// list or an unsupported file uploads and then fails the whole product save.
const ACCEPTED_MEDIA = ['image/', 'video/mp4', 'video/webm', 'video/quicktime']

function isAcceptedMedia(file: File): boolean {
  return ACCEPTED_MEDIA.some((type) =>
    type.endsWith('/') ? file.type.startsWith(type) : file.type === type,
  )
}

// Unified, form-backed media card. Single source of truth: form.media.
// Both new and edit pages use the same component; the only difference is
// whether form.media starts empty (new) or pre-hydrated from the persisted
// product (edit, via productToFormValues). Uploads, alt edits, reorders,
// and variant_ids assignments all live in form state and ride the same
// product POST/PATCH. The dedicated DELETE /media endpoint stays — we
// don't ship deletes inline (no implicit-omission semantics).
export function MediaCard({
  productId,
  variants,
  form,
  formKey = 'product',
}: {
  productId?: string
  /** The product form's key — names the media slots and the rows' extension fields. */
  formKey?: string
  // The MediaEditSheet's "assign to variant" pill row needs the list of
  // server-persisted variants — only those have an id that can ride the
  // PATCH's media[].variant_ids. Form-state variants without a server id
  // can't be assigned until the merchant saves.
  variants?: Variant[]
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  form: UseFormReturn<ProductFormValues, any, any>
}) {
  const { t } = useTranslation()
  const fileUpload = useFileUpload()
  const confirm = useConfirm()
  const [pending, setPending] = useState<PendingUpload[]>([])
  const [editingIndex, setEditingIndex] = useState<number | null>(null)
  const [addingVideo, setAddingVideo] = useState(false)
  const [pickingFromLibrary, setPickingFromLibrary] = useState(false)
  // Tiles picked for a bulk action, by their stable sortable id so a reorder
  // keeps the selection on the same files.
  const [selected, setSelected] = useState<Set<string>>(new Set())
  const mediaLibrary = getApiClient().mediaLibrary
  const fileInputRef = useRef<HTMLInputElement>(null)

  const items = useWatch({ control: form.control, name: 'media' }) ?? []

  // dnd-kit needs a stable id per row. Persisted items have one; new uploads
  // get their uploadId (assigned at completion). signed_id is fine as a
  // fallback for items hydrated server-side without an uploadId.
  const sortableIds = useMemo(
    () => items.map((m, i) => m.id ?? m.uploadId ?? m.signed_id ?? `idx-${i}`),
    [items],
  )

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 5 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  )

  const handleDragEnd = useCallback(
    (event: DragEndEvent) => {
      const { active, over } = event
      if (!over || active.id === over.id) return
      const current = form.getValues('media') ?? []
      const fromIndex = sortableIds.indexOf(String(active.id))
      const toIndex = sortableIds.indexOf(String(over.id))
      if (fromIndex === -1 || toIndex === -1) return
      const next = [...current]
      const [moved] = next.splice(fromIndex, 1)
      next.splice(toIndex, 0, moved)
      form.setValue(
        'media',
        next.map((m, i) => ({ ...m, position: i + 1 })),
        { shouldDirty: true },
      )
    },
    [form, sortableIds],
  )

  const handleFiles = useCallback(
    async (files: FileList | File[]) => {
      const fileArray = Array.from(files)
      for (const file of fileArray) {
        const uploadId = randomUUID()
        const preview = URL.createObjectURL(file)
        setPending((prev) => [...prev, { id: uploadId, file, preview, progress: 'uploading' }])
        try {
          const result = await fileUpload.mutateAsync(file)
          const current = form.getValues('media') ?? []
          form.setValue(
            'media',
            [
              ...current,
              {
                signed_id: result.signedId,
                alt: file.name,
                filename: file.name,
                position: current.length + 1,
                media_type: file.type.startsWith('video/')
                  ? ('video' as const)
                  : ('image' as const),
                previewUrl: preview,
                // Lets an uploaded video play in the editor before it is saved.
                videoUrl: file.type.startsWith('video/') ? preview : null,
                uploadId,
              },
            ],
            { shouldDirty: true },
          )
          setPending((prev) => prev.filter((p) => p.id !== uploadId))
        } catch (err) {
          console.error(`Upload failed for ${file.name}:`, err)
          setPending((prev) =>
            prev.map((p) => (p.id === uploadId ? { ...p, progress: 'error' as const } : p)),
          )
          const message = err instanceof Error ? err.message : t('admin.errors.unexpected')
          toastManager.add({
            type: 'error',
            title: t('admin.products.media.upload_failed', { name: file.name, message }),
          })
        }
      }
    },
    [fileUpload, form, t],
  )

  const handleDrop = useCallback(
    (e: React.DragEvent) => {
      e.preventDefault()
      const accepted = Array.from(e.dataTransfer.files).filter(isAcceptedMedia)
      const rejected = e.dataTransfer.files.length - accepted.length

      if (rejected > 0)
        toastManager.add({
          type: 'error',
          title: t('admin.products.media.unsupported_file', { count: rejected }),
        })
      if (accepted.length > 0) handleFiles(accepted)
    },
    [handleFiles, t],
  )

  const handleDragOver = useCallback((e: React.DragEvent) => {
    e.preventDefault()
  }, [])

  // An external video has no file to upload — it goes straight into form state
  // with its link, and the provider's own still stands in as the preview.
  // Appends entries that need no upload of their own — a video link, a
  // library pick, or whatever a `<formKey>.media.actions` widget hands over —
  // positioned after the existing ones. They save with the product.
  const appendMedia = useCallback(
    (entries: NewMediaEntry[]) => {
      const current = form.getValues('media') ?? []
      form.setValue(
        'media',
        [
          ...current,
          ...entries.map((entry, index) => ({
            ...entry,
            position: current.length + index + 1,
            uploadId: randomUUID(),
          })),
        ],
        { shouldDirty: true },
      )
    },
    [form],
  )

  const handleAddVideo = useCallback(
    (url: string) =>
      appendMedia([
        {
          media_type: 'external_video',
          external_video_url: url,
          previewUrl: parseVideoUrl(url)?.thumbnailUrl ?? undefined,
        },
      ]),
    [appendMedia],
  )

  // Files picked from the library become ordinary form entries carrying the
  // source's id. The product save places them, sharing the file rather than
  // uploading a second copy.
  const handleAddFromLibrary = useCallback(
    (picked: Media[]) =>
      appendMedia(
        picked.map((media) => ({
          source_media_id: media.id,
          alt: media.alt ?? undefined,
          filename: media.filename ?? null,
          media_type: (media.media_type ?? 'image') as MediaType,
          previewUrl: media.small_url ?? media.original_url ?? undefined,
          videoUrl: media.video_url ?? null,
          posterUrl: media.poster_url ?? null,
        })),
      ),
    [appendMedia],
  )

  /**
   * Takes the rows at `indices` out of the form. Saved rows are only marked
   * for removal — the product save deletes them — so a removal is an unsaved
   * change like any other, undone by Discard. Pre-save uploads just leave.
   */
  const removeEntries = useCallback(
    (indices: number[]) => {
      const current = form.getValues('media') ?? []
      const removed = new Set(indices.filter((index) => current[index]))
      if (removed.size === 0) return

      // A pre-save upload's preview is a Blob URL that Discard can never bring
      // back (it was never in the saved state), so release it now.
      for (const index of removed) {
        const entry = current[index]
        if (!entry.id && entry.previewUrl?.startsWith('blob:'))
          URL.revokeObjectURL(entry.previewUrl)
      }

      const removedIds = [...removed].flatMap((index) => current[index].id ?? [])
      if (removedIds.length > 0) {
        const marked = form.getValues('removed_media_ids') ?? []
        form.setValue('removed_media_ids', [...marked, ...removedIds], { shouldDirty: true })
      }

      const next = current
        .filter((_, i) => !removed.has(i))
        .map((m, i) => ({ ...m, position: i + 1 }))
      form.setValue('media', next, { shouldDirty: true })

      // Close or shift the edit sheet so it can't reference a stale index.
      setEditingIndex((open) => {
        if (open == null || removed.has(open)) return null
        return open - [...removed].filter((i) => i < open).length
      })
    },
    [form],
  )

  const handleDelete = useCallback(
    async (index: number) => {
      const confirmed = await confirm({
        message: t('admin.products.media.delete_confirm'),
        variant: 'destructive',
        confirmLabel: t('admin.actions.remove'),
      })
      if (confirmed) removeEntries([index])
    },
    [confirm, removeEntries, t],
  )

  // Revoke any remaining blob: previewUrls when the card unmounts (the
  // merchant navigated away mid-edit without saving). form.getValues is a
  // stable RHF method — listing it in deps wouldn't change effect timing
  // but it keeps the linter happy.
  useEffect(() => {
    return () => {
      const current = form.getValues('media') ?? []
      for (const m of current) {
        if (m.previewUrl?.startsWith('blob:')) URL.revokeObjectURL(m.previewUrl)
      }
    }
  }, [form])

  const editingEntry = editingIndex !== null ? items[editingIndex] : null

  // Read against the current rows, so a file removed elsewhere drops out.
  const selectedIndices = sortableIds.flatMap((id, i) => (selected.has(id) ? [i] : []))
  const selecting = selectedIndices.length > 0
  const allSelected = selecting && selectedIndices.length === items.length

  function toggleSelected(id: string) {
    setSelected((prev) => {
      const next = new Set(prev)
      if (next.has(id)) next.delete(id)
      else next.add(id)
      return next
    })
  }

  async function handleBulkDelete() {
    const count = selectedIndices.length
    const confirmed = await confirm({
      message: t('admin.products.media.delete_selected_confirm', { count }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.remove'),
    })
    if (!confirmed) return
    removeEntries(selectedIndices)
    setSelected(new Set())
  }

  return (
    <>
      <Section className="scroll-mt-[calc(var(--spacing-header-height)+1.5rem)]">
        <SectionHeader>
          {selecting ? (
            <>
              {/* The section keeps its name while the bar stands in for it. */}
              <SectionTitle className="sr-only">
                {t('admin.pages.products.section_media')}
              </SectionTitle>
              <div className="flex flex-1 items-center gap-2 font-medium text-base">
                <Checkbox
                  checked={allSelected}
                  indeterminate={!allSelected}
                  onCheckedChange={() =>
                    setSelected(allSelected ? new Set() : new Set(sortableIds))
                  }
                  aria-label={t('admin.products.media.select_all')}
                />
                {t('admin.products.media.selected_count', { count: selectedIndices.length })}
              </div>
              <SectionActions>
                <Button
                  type="button"
                  variant="destructive-ghost"
                  size="sm"
                  onClick={handleBulkDelete}
                >
                  <TrashIcon className="size-4" />
                  {t('admin.actions.remove')}
                </Button>
              </SectionActions>
            </>
          ) : (
            <>
              <SectionTitle>
                <ImageIcon className="size-4" />
                {t('admin.pages.products.section_media')}
              </SectionTitle>
              <SectionActions className="flex-wrap">
                {/* Only a panel with a library to browse offers this. */}
                {mediaLibrary && (
                  <Button
                    type="button"
                    variant="outline"
                    size="sm"
                    onClick={() => setPickingFromLibrary(true)}
                  >
                    <LibraryIcon />
                    {t('admin.products.media.add_from_library')}
                  </Button>
                )}
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={() => setAddingVideo(true)}
                >
                  <FilmIcon />
                  {t('admin.products.media.add_video')}
                </Button>
                <Slot
                  name={`${formKey}.media.actions`}
                  context={{ productId, addMedia: appendMedia }}
                />
              </SectionActions>
            </>
          )}
        </SectionHeader>
        {items.length > 0 || pending.length > 0 ? (
          <Card>
            <CardContent>
              <DndContext sensors={sensors} onDragEnd={handleDragEnd}>
                <SortableContext items={sortableIds} strategy={rectSortingStrategy}>
                  <div className="grid grid-cols-4 gap-3">
                    {items.map((media, index) => (
                      <SortableMediaThumbnail
                        key={sortableIds[index]}
                        sortableId={sortableIds[index]}
                        previewUrl={media.previewUrl ?? null}
                        downloadUrl={media.downloadUrl}
                        alt={media.alt ?? ''}
                        mediaType={media.media_type ?? 'image'}
                        selected={selected.has(sortableIds[index])}
                        selecting={selecting}
                        onToggleSelect={() => toggleSelected(sortableIds[index])}
                        onDelete={() => handleDelete(index)}
                        onEdit={() => setEditingIndex(index)}
                      />
                    ))}
                    {pending.map((upload) => (
                      <div
                        key={upload.id}
                        className="relative aspect-square overflow-hidden rounded-xl border border-border bg-muted"
                      >
                        {upload.file.type.startsWith('video/') ? (
                          <video
                            src={upload.preview}
                            muted
                            playsInline
                            preload="metadata"
                            className="size-full object-cover opacity-60"
                          />
                        ) : (
                          <img
                            src={upload.preview}
                            alt=""
                            className="size-full object-cover opacity-60"
                          />
                        )}
                        <div className="absolute inset-0 flex items-center justify-center">
                          {upload.progress === 'error' ? (
                            <span className="text-xs text-destructive font-medium">
                              {t('admin.products.media.upload_status_failed')}
                            </span>
                          ) : (
                            <Loader2Icon className="size-5 animate-spin text-muted-foreground" />
                          )}
                        </div>
                      </div>
                    ))}
                    {/* With media in place, the drop area is one more tile. */}
                    <button
                      type="button"
                      onDrop={handleDrop}
                      onDragOver={handleDragOver}
                      className={cn(dropAreaClassName, 'aspect-square p-2')}
                      aria-label={t('admin.products.media.drop_hint')}
                      title={t('admin.products.media.file_types_hint')}
                      onClick={() => fileInputRef.current?.click()}
                    >
                      <ImagePlusIcon className="size-6 text-muted-foreground" />
                    </button>
                  </div>
                </SortableContext>
              </DndContext>
            </CardContent>
          </Card>
        ) : (
          <button
            type="button"
            onDrop={handleDrop}
            onDragOver={handleDragOver}
            className={cn(dropAreaClassName, 'rounded-card')}
            onClick={() => fileInputRef.current?.click()}
          >
            <ImagePlusIcon className="size-6 text-muted-foreground" />
            <p className="text-base text-muted-foreground">{t('admin.products.media.drop_hint')}</p>
            <p className="text-xs text-muted-foreground">
              {t('admin.products.media.file_types_hint')}
            </p>
          </button>
        )}
        <input
          ref={fileInputRef}
          type="file"
          accept={ACCEPTED_MEDIA.map((type) => (type.endsWith('/') ? `${type}*` : type)).join(',')}
          multiple
          className="hidden"
          onChange={(e) => e.target.files && handleFiles(e.target.files)}
        />
      </Section>
      <AddVideoDialog open={addingVideo} onOpenChange={setAddingVideo} onAdd={handleAddVideo} />
      {/* Not merely closed — the dialog reads the store context on mount, and
          a panel without one has no library to pick from anyway. */}
      {mediaLibrary && (
        <MediaPickerDialog<Media>
          open={pickingFromLibrary}
          onOpenChange={setPickingFromLibrary}
          queryKey="product-media-library"
          // Products take video too, which offers the picker's Type filter.
          accept="image/png,image/jpeg,image/webp,image/gif,video/mp4,video/webm,video/quicktime"
          search={async (query, options) =>
            (await mediaLibrary?.list({
              limit: 48,
              ...mediaPickerListParams(query, options),
            })) ?? { data: [] }
          }
          // Uploads land in the library and arrive picked, ready to add.
          onUpload={
            mediaLibrary.create
              ? async (file) => {
                  const upload = await fileUpload.mutateAsync(file)
                  return (await mediaLibrary.create?.({
                    signed_id: upload.signedId,
                    alt: file.name,
                    // A video row validates its file as video; unset, it
                    // defaults to image and the upload is refused.
                    media_type: file.type.startsWith('video/') ? 'video' : 'image',
                  })) as Media
                }
              : undefined
          }
          onConfirm={handleAddFromLibrary}
        />
      )}
      {editingEntry && editingIndex !== null && (
        <MediaEditSheet
          form={form}
          mediaIndex={editingIndex}
          variants={variants ?? []}
          open
          onOpenChange={(open) => {
            if (!open) setEditingIndex(null)
          }}
          formKey={formKey}
          productId={productId}
        />
      )}
    </>
  )
}

function SortableMediaThumbnail({
  sortableId,
  previewUrl,
  alt,
  mediaType,
  downloadUrl,
  selected,
  selecting,
  onToggleSelect,
  onDelete,
  onEdit,
}: {
  sortableId: string
  previewUrl: string | null
  alt: string
  mediaType: MediaType
  /** Absent until the row is saved — a pre-save upload has no server URL. */
  downloadUrl?: string | null
  selected: boolean
  /** Any tile is selected: clicks select rather than edit, and boxes show. */
  selecting: boolean
  onToggleSelect: () => void
  onDelete: () => void
  onEdit: () => void
}) {
  const { t } = useTranslation()
  const { attributes, listeners, setNodeRef, transform, transition, isDragging } = useSortable({
    id: sortableId,
  })

  const style = {
    transform: CSS.Transform.toString(transform),
    transition,
  }

  return (
    <ContextMenu>
      <ContextMenuTrigger
        render={
          // Clicking opens the edit sheet; dragging is the corner grip's job.
          // The whole tile being the drag surface left no way to click it.
          // biome-ignore lint/a11y/useSemanticElements: the grip inside rules out a <button>
          <div
            ref={setNodeRef}
            style={style}
            data-slot="media-thumbnail"
            role="button"
            tabIndex={0}
            aria-pressed={selecting ? selected : undefined}
            // While any tile is selected a click adds to the selection, as in
            // a file browser; otherwise it opens the edit sheet.
            onClick={selecting ? onToggleSelect : onEdit}
            onKeyDown={(e) => {
              if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault()
                if (selecting) onToggleSelect()
                else onEdit()
              }
            }}
            className={cn(
              'group relative aspect-square cursor-pointer overflow-hidden rounded-xl border border-border-control bg-card outline-none transition-shadow focus-visible:shadow-field-focus',
              isDragging && 'opacity-40 ring-2 ring-primary/40',
            )}
          />
        }
      >
        {previewUrl && mediaType === 'video' ? (
          // An uploaded video has no still until a poster is set, so its own
          // first frame stands in — an <img> would render a broken icon.
          <video
            src={previewUrl}
            muted
            playsInline
            preload="metadata"
            className="pointer-events-none size-full object-contain"
          />
        ) : previewUrl ? (
          <img
            src={previewUrl}
            alt={alt}
            draggable={false}
            className="pointer-events-none size-full object-contain"
          />
        ) : (
          <div className="flex size-full items-center justify-center text-muted-foreground">
            {mediaType === 'image' ? (
              <ImagePlusIcon className="size-6" />
            ) : (
              <FilmIcon className="size-6" />
            )}
          </div>
        )}

        {/* Hover darkens the tile so its checkbox and grip stand out; a picked
            tile is washed out instead, so the picked files read at a glance
            without a ring around each one. */}
        <span
          aria-hidden
          className={cn(
            'pointer-events-none absolute inset-0 transition-colors',
            selected ? 'bg-card/50' : 'bg-black/0 group-hover:bg-black/50',
          )}
        />

        <Checkbox
          checked={selected}
          onCheckedChange={onToggleSelect}
          // Keep the click on the box from also opening the sheet.
          onClick={(e) => e.stopPropagation()}
          aria-label={t('admin.products.media.select_item', { name: alt })}
          className={cn(
            'absolute top-2 left-2 z-10 bg-card transition-opacity',
            !selecting &&
              !selected &&
              'opacity-0 group-hover:opacity-100 group-focus-within:opacity-100 focus-visible:opacity-100',
          )}
        />

        {mediaType !== 'image' && (
          <span className="pointer-events-none absolute bottom-2 left-2 z-10 flex size-6 items-center justify-center rounded-full bg-black/60 text-white">
            <PlayIcon className="size-3 fill-current" />
          </span>
        )}

        <DragHandle
          attributes={attributes}
          listeners={listeners}
          // Stop the click reaching the tile behind it, or picking the grip up
          // would also open the sheet. touch-none lets a touch drag start
          // without the browser treating it as a scroll.
          onClick={(e) => e.stopPropagation()}
          className="absolute right-1.5 top-1.5 z-10 h-auto w-auto touch-none rounded-md bg-background/80 p-1 opacity-0 shadow-sm backdrop-blur transition-opacity group-hover:opacity-100 group-focus-within:opacity-100"
        />
      </ContextMenuTrigger>

      {/* Right-click is the way in here; clicking a tile drags it, and the
          edit sheet is reachable from this menu. */}
      <ContextMenuContent>
        <ContextMenuItem onClick={onEdit}>
          <PencilIcon />
          {t('admin.actions.edit')}
        </ContextMenuItem>
        {downloadUrl && (
          // The URL carries a Content-Disposition attachment header, so
          // navigating to it downloads rather than opening a page.
          <ContextMenuItem
            onClick={() => {
              window.location.href = downloadUrl
            }}
          >
            <DownloadIcon />
            {t('admin.media_library.download')}
          </ContextMenuItem>
        )}
        <ContextMenuSeparator />
        <ContextMenuItem variant="destructive" onClick={onDelete}>
          <TrashIcon />
          {t('admin.actions.remove')}
        </ContextMenuItem>
      </ContextMenuContent>
    </ContextMenu>
  )
}

// ---------------------------------------------------------------------------
// Inventory
// ---------------------------------------------------------------------------

export function InventoryCard({
  form,
  stockLocationHref,
  actions,
}: FormCardProps & { stockLocationHref?: (id: string) => string; actions?: React.ReactNode }) {
  const { t } = useTranslation()
  // A gift card is prepaid money, never stock.
  const giftCard = useWatch({ control: form.control, name: 'gift_card' })
  if (giftCard) return null

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="orange">
          <WarehouseIcon className="size-4" />
          {t('admin.pages.products.section_inventory')}
        </SectionTitle>
        {actions && <SectionActions>{actions}</SectionActions>}
      </SectionHeader>
      <Card className="overflow-hidden">
        <InventorySection form={form} stockLocationHref={stockLocationHref} />
      </Card>
    </Section>
  )
}

// ---------------------------------------------------------------------------
// Custom Fields — edit-only placeholder ("save first")
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// SEO
// ---------------------------------------------------------------------------

export function SEOCard({ form, product }: FormCardProps & { product?: Product }) {
  const { t } = useTranslation()
  const slug = form.watch('slug')
  const metaTitle = form.watch('meta_title')
  const metaDescription = form.watch('meta_description')
  const name = form.watch('name')
  const { errors } = form.formState
  const invalid = Boolean(errors.slug || errors.meta_title || errors.meta_description)
  const [editing, setEditing] = useState(false)

  // A refused value has to be in view to be put right.
  useEffect(() => {
    if (invalid) setEditing(true)
  }, [invalid])

  const previewTitle = metaTitle || product?.name || name || ''
  const previewSlug =
    slug || product?.slug || t('admin.pages.products.new.preview_slug_placeholder')

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.pages.products.section_seo')}</CardTitle>
        <CardAction>
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            className="-my-1.5"
            aria-label={t('admin.products.seo.edit')}
            aria-expanded={editing}
            onClick={() => setEditing((open) => !open)}
          >
            <PencilIcon />
          </Button>
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        <div className="flex flex-col gap-1">
          <p className="text-base font-medium text-link truncate">{previewTitle}</p>
          <p className="text-xs text-(--status-green-fg) truncate">
            example.com/products/{previewSlug}
          </p>
          {metaDescription && (
            <p className="text-xs text-muted-foreground line-clamp-2">{metaDescription}</p>
          )}
        </div>

        {editing && (
          <>
            <Field>
              <FieldLabel htmlFor="product-slug">{t('admin.fields.slug.label')}</FieldLabel>
              <Input
                id="product-slug"
                placeholder={t('admin.products.seo.slug_placeholder')}
                aria-invalid={!!errors.slug || undefined}
                {...form.register('slug')}
              />
              <FieldError errors={[errors.slug]} />
            </Field>
            <Field>
              <FieldLabel htmlFor="product-meta-title">
                {t('admin.fields.meta_title.label')}
              </FieldLabel>
              <Input
                id="product-meta-title"
                placeholder={t('admin.products.seo.meta_title_placeholder')}
                aria-invalid={!!errors.meta_title || undefined}
                {...form.register('meta_title')}
              />
              <FieldError errors={[errors.meta_title]} />
            </Field>
            <Field>
              <FieldLabel htmlFor="product-meta-description">
                {t('admin.fields.meta_description.label')}
              </FieldLabel>
              <Textarea
                id="product-meta-description"
                rows={3}
                placeholder={t('admin.products.seo.meta_description_placeholder')}
                aria-invalid={!!errors.meta_description || undefined}
                {...form.register('meta_description')}
              />
              <FieldError errors={[errors.meta_description]} />
            </Field>
          </>
        )}
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------------------
// Status
// ---------------------------------------------------------------------------

export function StatusCard({
  form,
  reviewActions,
  children,
}: FormCardProps & {
  /**
   * Approve / Reject, supplied by the panel that can run them. Rendered only
   * while the product is actually in review, so an ordinary product's card is
   * unchanged.
   */
  reviewActions?: React.ReactNode
  /** Further parts of the card, such as `MarketAvailabilitySection`. */
  children?: React.ReactNode
}) {
  const { t } = useTranslation()
  const status = useWatch({ control: form.control, name: 'status' })

  // A product in a review status sits on one nobody assigns — it got there by
  // a seller submitting or an operator deciding. Listing it anyway is what
  // lets the picker render the product's actual state instead of a raw value
  // with no matching option (docs/plans/6.0-seller-product-submission.md).
  //
  // Only `proposed` locks the control. That is a decision still to be made,
  // and it is made with Approve or Reject. `rejected` is a decision already
  // made, so the operator can move the product on from here like any other —
  // overriding their own refusal is not a review action, and leaving the
  // picker disabled there was a dead end with no way out.
  const inReview = Boolean(status) && !ASSIGNABLE_PRODUCT_STATUSES.includes(status as string)
  const awaitingDecision = status === 'proposed'
  const values = inReview
    ? [status as string, ...ASSIGNABLE_PRODUCT_STATUSES]
    : ASSIGNABLE_PRODUCT_STATUSES

  return (
    <SharedStatusCard<ProductFormValues>
      control={form.control as Control<ProductFormValues>}
      name="status"
      title={t('admin.fields.status.label')}
      label={t('admin.fields.status.label')}
      disabled={awaitingDecision}
      description={awaitingDecision ? t('admin.pages.products.status_under_review') : undefined}
      actions={inReview ? reviewActions : undefined}
      options={values.map((value) => ({
        value,
        label: t(`admin.pages.products.status_options.${value}`),
      }))}
    >
      {children}
    </SharedStatusCard>
  )
}

// ---------------------------------------------------------------------------
// Categorization
// ---------------------------------------------------------------------------

export function CategorizationCard({ form }: FormCardProps) {
  const { t } = useTranslation()
  // Each picker shows only when the panel's client registers its source: a
  // seller's registers types and delivery profiles but not the filing
  // vocabulary (categories, collections, tags), which is the operator's.
  const client = getApiClient()
  const { data: categoriesData } = useCategories()
  const { data: collectionsData } = useCollections()
  const { data: productTypesData } = useProductTypes()
  const productTypes = productTypesData?.data ?? []
  const { data: deliveryProfilesData } = useDeliveryProfiles()
  const deliveryProfiles = useMemo(() => deliveryProfilesData?.data ?? [], [deliveryProfilesData])
  // A gift card is always delivered digitally; the API assigns the profile.
  const giftCard = useWatch({ control: form.control, name: 'gift_card' })
  // A product with no profile of its own ships on the store default, so the
  // select shows that rather than an empty trigger the merchant has to guess at.
  const defaultDeliveryProfileId = deliveryProfiles.find((profile) => profile.default)?.id
  const selectedProductTypeId = form.watch('product_type_id') as string | null | undefined
  const { data: selectedProductType } = useProductType(selectedProductTypeId ?? undefined)
  // Resolved by id: the type may reference option types beyond the first page
  // of the global list, which would otherwise drop out of the hint.
  const { data: typeOptionTypesData } = useOptionTypesByIds(selectedProductType?.option_type_ids)
  const optionTypes = useMemo(() => typeOptionTypesData?.data ?? [], [typeOptionTypesData])

  // The server seeds the type's categories onto the product when it is saved.
  // Prefilling them here means the merchant sees what they are about to get and
  // can still edit the list first. Additive, like the server: nothing they
  // already picked is removed.
  // Named rather than counted: on a product that already has variants the
  // builder won't surface these, so the name is the only signal the merchant
  // gets about what the type contributes.
  const typeOptionTypeNames = useMemo(() => {
    // Served already named by a seller's API, so the hint needs no lookup.
    const labels = selectedProductType?.option_type_labels
    if (labels?.length) return labels

    const ids = selectedProductType?.option_type_ids ?? []
    return ids
      .map((id) => optionTypes.find((optionType) => optionType.id === id))
      .filter((optionType) => optionType !== undefined)
      .map((optionType) => optionType.label ?? optionType.name ?? '')
      .filter(Boolean)
  }, [selectedProductType?.option_type_labels, selectedProductType?.option_type_ids, optionTypes])

  // Seed type categories only when the merchant picks or changes the product
  // type — not when an existing product opens and the type record loads async.
  const previousProductTypeIdRef = useRef<string | null | undefined>(undefined)

  useEffect(() => {
    // Only where the panel files products at all: a seller's client registers
    // no categories, so seeding them would dirty the form with ids their API
    // drops on save — an unsaved-changes prompt over a field they cannot see.
    if (!client.categories) return

    const currentTypeId = selectedProductTypeId ?? null

    if (previousProductTypeIdRef.current === undefined) {
      previousProductTypeIdRef.current = currentTypeId
      return
    }

    if (!currentTypeId || selectedProductType?.id !== currentTypeId) return

    const typeChanged = previousProductTypeIdRef.current !== currentTypeId
    if (!typeChanged) return

    previousProductTypeIdRef.current = currentTypeId

    const categoryIds = selectedProductType.category_ids
    if (!categoryIds?.length) return

    const current = (form.getValues('category_ids') as string[] | undefined) ?? []
    const missing = categoryIds.filter((id) => !current.includes(id))
    if (missing.length === 0) return

    form.setValue('category_ids', [...current, ...missing], { shouldDirty: true })
  }, [selectedProductTypeId, selectedProductType, form, client.categories])
  // Automatic collections rebuild their members from rules, so a hand-picked
  // membership would be dropped on the next regeneration — offer manual only.
  // Memoized: `initialItems` feeds a useEffect + useMemo inside
  // ResourceMultiAutocomplete, so a fresh array each render would re-run both
  // on every keystroke in the product form.
  const manualCollections = useMemo(
    () => collectionsData?.data.filter((collection) => !collection.automatic),
    [collectionsData],
  )
  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.pages.products.section_categorization')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        {client.productTypes && (
          <Field>
            <FieldLabel>{t('admin.fields.product.product_type_id.label')}</FieldLabel>
            <Controller
              name="product_type_id"
              control={form.control}
              render={({ field }) => (
                <Select value={field.value ?? ''} onValueChange={(v) => field.onChange(v || null)}>
                  <SelectTrigger className="w-full">
                    <SelectValue placeholder={t('admin.products.product_type_placeholder')}>
                      {(v) =>
                        productTypes.find((pt) => pt.id === v)?.name ??
                        t('admin.products.product_type_placeholder')
                      }
                    </SelectValue>
                  </SelectTrigger>
                  <SelectContent>
                    {productTypes.map((productType) => (
                      <SelectItem key={productType.id} value={productType.id}>
                        {productType.name}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              )}
            />
            <span className="text-muted-foreground text-xs">
              {t('admin.fields.product.product_type_id.help')}
            </span>
            {typeOptionTypeNames.length > 0 && (
              <span className="text-muted-foreground text-xs">
                {t('admin.products.product_type_adds_options', {
                  options: typeOptionTypeNames.join(', '),
                  count: typeOptionTypeNames.length,
                })}
              </span>
            )}
          </Field>
        )}

        {/* A panel whose client registers no delivery profiles cannot write
            one, so it does not offer the field rather than showing an edit
            that goes nowhere. Gated on the registration, not on the rows
            having arrived: keyed on the list, the field would vanish and
            reappear as the fetch settles. */}
        {client.deliveryProfiles && !giftCard && (
          <Field>
            <FieldLabel>{t('admin.fields.product.delivery_profile_id.label')}</FieldLabel>
            <Controller
              name="delivery_profile_id"
              control={form.control}
              render={({ field }) => (
                <Select
                  value={field.value ?? defaultDeliveryProfileId ?? ''}
                  onValueChange={(v) => field.onChange(v || null)}
                >
                  <SelectTrigger className="w-full">
                    <SelectValue>
                      {(v) => deliveryProfiles.find((profile) => profile.id === v)?.name ?? ''}
                    </SelectValue>
                  </SelectTrigger>
                  <SelectContent>
                    {deliveryProfiles.map((profile) => (
                      <SelectItem key={profile.id} value={profile.id}>
                        {profile.name}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              )}
            />
            <span className="text-muted-foreground text-xs">
              {t('admin.fields.product.delivery_profile_id.help')}
            </span>
          </Field>
        )}

        {client.categories && (
          <Field>
            <FieldLabel>{t('admin.fields.product.category_ids.label')}</FieldLabel>
            <Controller
              name="category_ids"
              control={form.control}
              render={({ field }) => (
                <ResourceMultiAutocomplete
                  {...categoryAutocompleteProps('product-edit-category-picker')}
                  initialItems={categoriesData?.data}
                  value={field.value ?? []}
                  onChange={field.onChange}
                />
              )}
            />
          </Field>
        )}

        {client.collections && (
          <Field>
            <FieldLabel>{t('admin.fields.product.collection_ids.label')}</FieldLabel>
            <Controller
              name="collection_ids"
              control={form.control}
              render={({ field }) => (
                <ResourceMultiAutocomplete
                  {...collectionAutocompleteProps('product-edit-collection-picker')}
                  initialItems={manualCollections}
                  value={field.value ?? []}
                  onChange={field.onChange}
                />
              )}
            />
            <span className="text-muted-foreground text-xs">
              {t('admin.fields.product.collection_ids.help')}
            </span>
          </Field>
        )}

        {/* Tags are the store's own vocabulary, so only a panel that manages
            it offers the field (docs/plans/6.0-multi-vendor-marketplace.md). */}
        {client.tags && (
          <Field>
            <FieldLabel>{t('admin.fields.product.tags.label')}</FieldLabel>
            <Controller
              name="tags"
              control={form.control}
              render={({ field }) => (
                <TagCombobox
                  taggableType="product"
                  value={field.value ?? []}
                  onChange={field.onChange}
                />
              )}
            />
          </Field>
        )}
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------------------
// Market availability
// ---------------------------------------------------------------------------

/**
 * Which markets may see and buy the product. Every market by default; the
 * other two modes name markets to leave out or keep to. A market that
 * excludes the product hides it everywhere, its own page included
 * (docs/plans/6.1-product-market-availability.md).
 */
function MarketAvailabilityFields({ form }: FormCardProps) {
  const { t } = useTranslation()
  const { data: marketsData } = useMarkets()
  const markets = useMemo(() => marketsData?.data ?? [], [marketsData])
  const mode = useWatch({ control: form.control, name: 'market_availability' }) ?? 'all'
  const { errors } = useFormState({ control: form.control, name: 'market_ids' })

  return (
    <div className="flex flex-col gap-3">
      <Field>
        <Controller
          name="market_availability"
          control={form.control}
          render={({ field }) => (
            <Select
              value={mode}
              onValueChange={(value) => {
                // The markets mean the opposite under the other mode, so they
                // are never carried across a change.
                if (value !== mode) form.setValue('market_ids', [], { shouldDirty: true })
                field.onChange(value)
              }}
            >
              <SelectTrigger
                className="w-full"
                aria-label={t('admin.fields.product.market_availability.label')}
              >
                <SelectValue>
                  {t(`admin.fields.product.market_availability.options.${mode}`)}
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                {PRODUCT_MARKET_AVAILABILITIES.map((option) => (
                  <SelectItem key={option} value={option}>
                    {t(`admin.fields.product.market_availability.options.${option}`)}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
        />
        <span className="text-muted-foreground text-xs">
          {t(`admin.fields.product.market_availability.help.${mode}`)}
        </span>
      </Field>

      {mode !== 'all' && (
        <Field>
          <FieldLabel>{t('admin.fields.product.market_ids.label')}</FieldLabel>
          <Controller
            name="market_ids"
            control={form.control}
            render={({ field }) => (
              <MarketMultiCombobox
                markets={markets}
                value={field.value ?? []}
                onValueChange={field.onChange}
                placeholder={t('admin.fields.product.market_ids.placeholder')}
                ariaLabel={t('admin.fields.product.market_ids.label')}
              />
            )}
          />
          <FieldError errors={[errors.market_ids]} />
        </Field>
      )}
    </div>
  )
}

/** The markets as one part of a card, after the product's status. */
export function MarketAvailabilitySection({ form }: FormCardProps) {
  const { t } = useTranslation()
  if (!getApiClient().markets) return null

  return (
    <CardSection title={t('admin.pages.products.market_availability.title')}>
      <MarketAvailabilityFields form={form} />
    </CardSection>
  )
}

/**
 * The Markets card, shared by the operator's dashboard and the seller panel.
 * Renders nothing for a panel whose client registers no markets.
 */
export function MarketAvailabilityCard({ form }: FormCardProps) {
  const { t } = useTranslation()
  const client = getApiClient()
  if (!client.markets) return null

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.pages.products.market_availability.title')}</CardTitle>
      </CardHeader>
      <CardContent>
        <MarketAvailabilityFields form={form} />
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------------------
// Tax
// ---------------------------------------------------------------------------

/**
 * Sells the product as a gift card: each variant is a denomination priced at
 * its face value. The API switches off stock, tax and promotions and moves
 * the product to digital delivery; the inventory and tax cards hide while it
 * is on. Operator-only, so the seller panel never renders it. `locked` once
 * the product has sold: the API refuses the switch then, so the form says so
 * up front.
 */
export function GiftCardCard({ form, locked = false }: FormCardProps & { locked?: boolean }) {
  const { t } = useTranslation()
  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.fields.product.gift_card.label')}</CardTitle>
      </CardHeader>
      <CardContent>
        <GiftCardField form={form} locked={locked} />
      </CardContent>
    </Card>
  )
}

/** The switch as one part of a card, after the product's tax. */
export function GiftCardSection({ form, locked = false }: FormCardProps & { locked?: boolean }) {
  return (
    <section>
      <GiftCardField form={form} locked={locked} />
    </section>
  )
}

function GiftCardField({ form, locked }: FormCardProps & { locked: boolean }) {
  const { t } = useTranslation()
  return (
    <Field>
      <div className="flex items-center justify-between gap-4">
        <FieldLabel htmlFor="product-gift-card">
          {t('admin.fields.product.gift_card.switch')}
        </FieldLabel>
        <Controller
          name="gift_card"
          control={form.control}
          render={({ field }) => (
            <Switch
              id="product-gift-card"
              checked={!!field.value}
              onCheckedChange={field.onChange}
              disabled={locked}
            />
          )}
        />
      </div>
      <span className="text-muted-foreground text-xs">
        {t(
          locked ? 'admin.fields.product.gift_card.locked' : 'admin.fields.product.gift_card.help',
        )}
      </span>
    </Field>
  )
}

export function TaxCard({
  form,
  children,
}: FormCardProps & {
  /** Further parts of the card, such as `GiftCardSection`; they stay when the tax does not apply. */
  children?: React.ReactNode
}) {
  const { t } = useTranslation()
  const { data: taxCategoriesResponse } = useTaxCategories()
  const taxCategories = taxCategoriesResponse?.data ?? []
  const variants = useWatch({ control: form.control, name: 'variants' }) ?? []
  const { dirtyFields } = useFormState({ control: form.control, name: 'tax_category_id' })
  const showApplyToVariantsNotice = Boolean(dirtyFields.tax_category_id) && variants.length > 1
  const productTaxCategoryId = useWatch({ control: form.control, name: 'tax_category_id' })
  const overrides = useMemo(
    () =>
      variants
        .map((variant, index) => ({ variant, index }))
        .filter(({ variant }) =>
          variantTaxCategoryDiffersFromProduct(variant, productTaxCategoryId),
        ),
    [variants, productTaxCategoryId],
  )

  // Selling a gift card is a prepayment: the tax is due on what it buys.
  const giftCard = useWatch({ control: form.control, name: 'gift_card' })

  const clearVariantTaxOverride = (variantIndex: number) => {
    form.setValue(`variants.${variantIndex}.tax_category_id`, null, { shouldDirty: true })
  }

  const labelForVariant = (variant: VariantFormValues) => {
    if (variant.options.length > 0) {
      return variant.options.map((option) => `${option.name}: ${option.value}`).join(', ')
    }
    return variant.sku?.trim() || t('admin.products.variants.default_variant')
  }

  if (giftCard && !children) return null

  return (
    <Card>
      {!giftCard && (
        <CardHeader>
          <CardTitle>{t('admin.fields.tax.label')}</CardTitle>
        </CardHeader>
      )}
      <CardSections>
        {!giftCard && (
          <section className="flex flex-col gap-4">
            <Field>
              <FieldLabel>{t('admin.fields.tax_category_id.label')}</FieldLabel>
              <Controller
                name="tax_category_id"
                control={form.control}
                render={({ field }) => (
                  <Select
                    value={field.value ?? ''}
                    onValueChange={(v) => field.onChange(v || null)}
                  >
                    <SelectTrigger className="w-full">
                      <SelectValue placeholder={t('admin.products.tax_category_placeholder')}>
                        {(v) =>
                          taxCategories.find((c) => c.id === v)?.name ??
                          t('admin.products.tax_category_placeholder')
                        }
                      </SelectValue>
                    </SelectTrigger>
                    <SelectContent>
                      {taxCategories.map((cat) => (
                        <SelectItem key={cat.id} value={cat.id}>
                          {cat.name}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                )}
              />
            </Field>

            {showApplyToVariantsNotice && (
              <Alert variant="info">
                <InfoIcon />
                <AlertDescription>
                  {t('admin.products.tax.apply_to_variants_help')}
                </AlertDescription>
              </Alert>
            )}

            {overrides.length > 0 && (
              <Item variant="outline" className="flex-col items-stretch gap-1">
                <p className="font-medium">{t('admin.products.tax.variant_overrides_heading')}</p>
                <p className="text-muted-foreground">
                  {t('admin.products.tax.variant_overrides_description')}
                </p>
                <ul className="mt-2 space-y-2">
                  {overrides.map(({ variant, index }) => {
                    const categoryName =
                      taxCategories.find((c) => c.id === variant.tax_category_id)?.name ??
                      variant.tax_category_id
                    return (
                      <li
                        key={variant.id ?? `variant-tax-${index}`}
                        className="flex flex-wrap items-center justify-between gap-2"
                      >
                        <span>
                          {labelForVariant(variant)}
                          <span className="text-muted-foreground"> — {categoryName}</span>
                        </span>
                        <Button
                          type="button"
                          variant="outline"
                          size="sm"
                          onClick={() => clearVariantTaxOverride(index)}
                        >
                          {t('admin.products.tax.clear_variant_override')}
                        </Button>
                      </li>
                    )
                  })}
                </ul>
              </Item>
            )}
          </section>
        )}
        {children}
      </CardSections>
    </Card>
  )
}
