import { zodResolver } from '@hookform/resolvers/zod'
import {
  CategorizationCard,
  DigitalAssetsCard,
  extensionFormValues,
  extensionRowValues,
  extensionSubmitValues,
  GeneralCard,
  InventoryCard,
  MarketAvailabilityCard,
  MediaCard,
  mapSpreeErrorsToForm,
  newProductFormDefaults,
  PageHeader,
  type PanelProduct,
  PricesCard,
  type ProductFormValues,
  productFormSchema,
  productToFormValues,
  Slot,
  Subject,
  useAssignableVariants,
  useCommitRemovedProductMedia,
  usePermissions,
  VariantsCard,
  variantToWirePayload,
  withExtensionRowValues,
} from '@spree/dashboard-core'
import { FormActions, ResourceLayout, StatusBadge, toastManager } from '@spree/dashboard-ui'
import type { ProductCreateParams } from '@spree/seller-sdk'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useNavigate, useParams } from '@tanstack/react-router'
import { type ReactNode, useEffect, useRef, useState } from 'react'
import { FormProvider, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../api-client'
import { CenteredMessage } from '../components/centered-message'
import { ProductStatusCard } from '../components/product-status-card'
import { RetryableError } from '../components/retryable-error'
import { useAccount } from '../hooks/use-account'
import { useCurrentSeller } from '../hooks/use-current-seller'

/** Everything the form edits, in one request. */
const PRODUCT_EXPAND = [
  'variants',
  'variants.prices',
  'variants.stock_levels',
  'variants.stock_levels.stock_location',
  'default_variant',
  'default_variant.prices',
  'default_variant.stock_levels',
  'default_variant.stock_levels.stock_location',
  'media',
  'submission',
].join(',')

/**
 * One product, created or edited.
 *
 * The same cards the operator's dashboard renders, in the same order, from
 * `@spree/dashboard-core` — the two forms are one form, and the differences
 * are only what a seller may not do. Publishing to channels and tax category
 * are absent because they are marketplace configuration, the Categorization
 * card offers only the product type and delivery profile (filing a listing
 * under categories, collections and tags is the operator's at review), and
 * status is not a field here at all: a seller submits for review and the
 * marketplace decides (docs/plans/6.0-seller-product-submission.md).
 */
export function ProductPage({ mode }: { mode: 'new' | 'edit' }) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const params = useParams({ strict: false }) as { productId?: string }
  const productId = mode === 'edit' ? params.productId : undefined
  const navigate = useNavigate()
  const queryClient = useQueryClient()
  const { permissions } = usePermissions()
  const canSave = permissions.can(mode === 'new' ? 'create' : 'update', Subject.Product)
  // Stock counts and inventory tracking are `write_stock`'s: a save naming them without it is refused.
  const canEditStock = permissions.can('update', Subject.StockLevel)
  const commitRemovedMedia = useCommitRemovedProductMedia(productId ?? '')

  const productKey = ['seller', sellerId, 'product', productId]
  const {
    data: product,
    isLoading,
    isError,
    refetch,
  } = useQuery({
    queryKey: productKey,
    queryFn: () => sellerClient().products.get(productId as string, PRODUCT_EXPAND),
    enabled: !!productId,
  })

  // The seller panel has no StoreProvider — its tenant is a seller and the
  // store is derived server-side — so the currencies the price cards need
  // come from `/me`, which reports the store's.
  const { data: seller } = useCurrentSeller()

  const form = useForm<ProductFormValues>({
    // Cast for the same reason the operator's form does: `z.coerce.number()`
    // infers `unknown` input, which the resolver's generic will not accept.
    resolver: zodResolver(productFormSchema) as any,
    // The operator's defaults, which seed one placeholder variant — without
    // it the Prices and Inventory cards render no row, so a seller could not
    // price or stock a new listing at all.
    defaultValues: { ...newProductFormDefaults(), ...extensionFormValues('seller.product', null) },
  })

  // Read here so the form tracks it from the first render: Save mounts only
  // once permissions arrive, and its own subscription would miss edits made
  // before then.
  const isDirty = form.formState.isDirty

  const assignableVariants = useAssignableVariants(form.control, product?.variants)
  // Bumped on a successful save or a discard; settles the Variants card's pending removals.
  const [variantsSettled, setVariantsSettled] = useState(0)
  // Whether this marketplace lets sellers upload files, and of which types,
  // comes with the account the panel already holds.
  const marketplace = useAccount().data?.store
  // Only an approved seller may add to the marketplace's options.
  const optionAdditions =
    seller?.status === 'approved' ? (marketplace?.seller_option_additions ?? 'none') : 'none'

  const save = useMutation({
    mutationFn: ({
      values,
      extensionValues,
    }: {
      values: ProductFormValues
      extensionValues: Record<string, unknown>
    }) => {
      const payload: ProductCreateParams = {
        ...extensionValues,
        name: values.name,
        description: values.description,
        slug: values.slug || undefined,
        meta_title: values.meta_title ?? undefined,
        meta_description: values.meta_description ?? undefined,
        // Null is a real value here — it detaches the type. The profile has
        // no such state: a product always ships under one, so an empty pick
        // means "leave it".
        product_type_id: values.product_type_id ?? null,
        delivery_profile_id: values.delivery_profile_id ?? undefined,
        market_availability: values.market_availability,
        market_ids: values.market_ids,
        // Variants are the whole intent: one the seller removed is absent
        // here, which tells the API to drop it. Media is not — a file left out
        // stays, and removed files go through the media DELETE after the save.
        // The video address and the focal point ride along because the
        // cards offer both — an allow-list that omitted them let a seller
        // set a crop or paste a video URL and watch it vanish on save.
        media: (values.media ?? []).map((item) => ({
          ...extensionRowValues('seller.product.media', item),
          id: item.id,
          signed_id: item.signed_id ?? undefined,
          poster_signed_id: item.poster_signed_id ?? undefined,
          alt: item.alt ?? undefined,
          position: item.position,
          media_type: item.media_type,
          external_video_url: item.external_video_url ?? undefined,
          focal_point_x: item.focal_point_x ?? undefined,
          focal_point_y: item.focal_point_y ?? undefined,
          variant_ids: item.variant_ids,
        })),
        variants: (values.variants ?? []).map((variant, index) => {
          const wire = variantToWirePayload(variant, index, 'seller.product')
          if (canEditStock) return wire
          const { stock_levels: _stockLevels, track_inventory: _trackInventory, ...rest } = wire
          return rest
        }) as ProductCreateParams['variants'],
      }

      return productId
        ? sellerClient().products.update(productId, payload)
        : sellerClient().products.create(payload)
    },
    onSuccess: (saved) => {
      void queryClient.invalidateQueries({ queryKey: ['seller-products'] })
      // Invalidated, never seeded: the write's response carries no expands, so
      // planting it would blank the variants and media the form is showing —
      // the reset effect would read a product whose collections are undefined.
      void queryClient.invalidateQueries({ queryKey: ['seller', sellerId, 'product', saved.id] })
      toastManager.add({ type: 'success', title: t('products.saved') })
      if (!productId) {
        // Replace history rather than pushing — otherwise back lands on the
        // (now-stale) new product form.
        navigate({
          to: '/$sellerId/products/$productId',
          params: { sellerId, productId: saved.id },
          replace: true,
        })
      }
    },
  })

  const savePending = save.isPending

  // Reset once the record arrives, so the inputs show what was last saved
  // rather than the blank defaults the form mounted with.
  //
  // Never over unsaved work: submitting for review or saving invalidates this
  // query, and a plain reset would throw away whatever the seller had typed
  // but not saved. A dirty form keeps every value as it is and only takes the
  // record as its saved state, so Discard goes back to what was last saved
  // rather than to the page as first loaded. Values are kept whole, not by
  // field path, so an edit can't land on a different variant.
  //
  // Not while a save is in flight: a reset there would also clear the form's
  // submitting state. The save's own refetch re-runs this once it settles.
  // Only for a product not applied yet: a save the API rejected leaves it as
  // it was, and resetting again would clear the errors mapped onto the form.
  const hydratedRef = useRef<typeof product>(undefined)
  useEffect(() => {
    if (!product || savePending || product === hydratedRef.current) return
    hydratedRef.current = product

    const dirty = form.formState.isDirty
    form.reset(
      {
        ...productToFormValues(product as PanelProduct, product.media, 'seller.product'),
        ...extensionFormValues('seller.product', product),
      },
      { keepValues: dirty, keepDirty: dirty },
    )
  }, [product, form, savePending])

  async function onSubmit(values: ProductFormValues) {
    // Enter in a field still submits the form when Save is hidden.
    if (!canSave) return
    // The form stays editable while saving: the seller may keep typing, or
    // reorder media, which is a programmatic setValue with no event type.
    let editedWhileSaving = false
    const watcher = form.watch(() => {
      editedWhileSaving = true
    })
    try {
      // Raw form state, not `values`: the Zod parse strips keys the schema
      // doesn't know, which is every field a slot widget registered.
      await save.mutateAsync({
        values: withExtensionRowValues('seller.product', values, form.getValues()),
        extensionValues: extensionSubmitValues('seller.product', form),
      })
      watcher.unsubscribe()
      setVariantsSettled((n) => n + 1)
      // Saved: what was submitted is now the baseline, or the refetch that
      // follows would find the form dirty and keep it that way. Edits typed
      // during the save were not sent, so they stay dirty and survive it.
      if (!editedWhileSaving) form.reset(form.getValues())
      // Files the seller removed go only once the product itself saved.
      if (productId && values.removed_media_ids?.length) {
        const failed = await commitRemovedMedia(values.removed_media_ids)
        if (failed > 0) toastManager.add({ type: 'error', title: t('common.error') })
        // Committed: the next save must not try them again.
        form.setValue('removed_media_ids', [], { shouldDirty: false })
        // The product refetched on save may still list them; read it again.
        await queryClient.invalidateQueries({ queryKey: productKey })
      }
    } catch (err) {
      watcher.unsubscribe()
      if (!mapSpreeErrorsToForm(err, form.setError)) {
        toastManager.add({
          type: 'error',
          title: err instanceof Error ? err.message : t('common.error'),
        })
      }
    }
  }

  if (mode === 'edit' && isLoading) return <CenteredMessage>{t('common.loading')}</CenteredMessage>
  if (mode === 'edit' && isError) return <RetryableError onRetry={() => refetch()} />
  if (mode === 'edit' && !product)
    return <CenteredMessage>{t('products.not_found')}</CenteredMessage>

  return (
    <FormProvider {...form}>
      <form
        onSubmit={form.handleSubmit(onSubmit, (errors) => {
          // A schema rejection otherwise does nothing visible: the fields at
          // fault may be in a card the seller cannot see.
          toastManager.add({
            type: 'error',
            title: t('common.error'),
            description: Object.keys(errors).join(', '),
          })
        })}
      >
        {form.formState.errors.root?.message && (
          <p className="text-destructive text-base" role="alert">
            {form.formState.errors.root.message}
          </p>
        )}
        <ResourceLayout
          header={
            <PageHeader
              title={product?.name ?? t('products.new_title')}
              backTo="products"
              resource={product}
              endpoint={product ? `/api/v3/seller/products/${product.id}` : undefined}
              badges={
                product?.status ? (
                  <StatusBadge
                    status={product.status}
                    label={t(`products.statuses.${product.status}`)}
                  />
                ) : undefined
              }
              actions={
                canSave && (
                  <FormActions
                    form={form}
                    dirty={isDirty}
                    saveLabel={t('common.save')}
                    onDiscard={() => {
                      form.reset()
                      setVariantsSettled((n) => n + 1)
                    }}
                  />
                )
              }
            />
          }
          main={
            <>
              <ReadOnlyUnless editable={canSave}>
                <GeneralCard form={form} />
                <MediaCard
                  productId={productId}
                  variants={assignableVariants}
                  form={form}
                  formKey="seller.product"
                  readOnly={!canSave}
                />
              </ReadOnlyUnless>
              {/* Outside the fieldset: a reader still opens each variant's details. */}
              <VariantsCard
                form={form}
                formKey="seller.product"
                seedFromType={mode === 'new'}
                settled={variantsSettled}
                saving={savePending}
                readOnly={!canSave}
                currencies={seller?.supported_currencies}
                defaultCurrency={seller?.default_currency}
                canAddOptionTypes={optionAdditions === 'types_and_values'}
                canAddOptionValues={optionAdditions !== 'none'}
              />
              <PricesCard
                form={form}
                productName={product?.name ?? ''}
                currencies={seller?.supported_currencies}
                defaultCurrency={seller?.default_currency}
                readOnly={!canSave}
              />
              {canEditStock && (
                <ReadOnlyUnless editable={canSave}>
                  <InventoryCard form={form} />
                </ReadOnlyUnless>
              )}
              <DigitalAssetsCard
                productId={productId}
                variants={assignableVariants}
                readOnly={!marketplace?.seller_digital_assets_enabled}
                accept={marketplace?.seller_digital_asset_content_types}
                notice={
                  product?.status === 'active' && marketplace?.review_seller_digital_asset_changes
                    ? t('products.digital_files_review_notice')
                    : undefined
                }
              />
              <ReadOnlyUnless editable={canSave}>
                <Slot name="seller.product.form_main" context={{ product, mode }} />
              </ReadOnlyUnless>
            </>
          }
          sidebar={
            <ReadOnlyUnless editable={canSave}>
              {productId && product && (
                <ProductStatusCard
                  product={product}
                  hasUnsavedChanges={form.formState.isDirty}
                  onDone={() => {
                    void queryClient.invalidateQueries({ queryKey: productKey })
                    void queryClient.invalidateQueries({ queryKey: ['seller-products'] })
                  }}
                />
              )}
              <CategorizationCard form={form} />
              <MarketAvailabilityCard form={form} />
              <Slot name="seller.product.form_sidebar" context={{ product, mode }} />
            </ReadOnlyUnless>
          }
        />
      </form>
    </FormProvider>
  )
}

// Without write access the form is shown, not edited: nothing in it could be
// saved or discarded. Writers get no wrapper at all.
function ReadOnlyUnless({ editable, children }: { editable: boolean; children: ReactNode }) {
  if (editable) return <>{children}</>
  return (
    <fieldset disabled className="contents">
      {children}
    </fieldset>
  )
}
