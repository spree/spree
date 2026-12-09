import { zodResolver } from '@hookform/resolvers/zod'
import { type Product, SpreeError } from '@spree/admin-sdk'
import {
  CategorizationCard,
  DigitalAssetsCard,
  extensionFormValues,
  extensionSubmitValues,
  GeneralCard,
  GiftCardCard,
  InventoryCard,
  MarketAvailabilityCard,
  MediaCard,
  mapSpreeErrorsToForm,
  mediaToFormValues,
  omitUnchangedListFields,
  PageHeader,
  PricesCard,
  type ProductFormValues,
  prepareVariantsTaxForProductSave,
  productFormSchema,
  productToFormValues,
  RecordMetadataCard,
  SEOCard,
  type SettledVariants,
  Slot,
  StatusCard,
  TaxCard,
  useAssignableVariants,
  useCommitRemovedProductMedia,
  VariantsCard,
  variantToWirePayload,
  withExtensionRowValues,
} from '@spree/dashboard-core'
import {
  ErrorState,
  FormActions,
  ResourceLayout,
  Skeleton,
  StatusBadge,
  toastManager,
  useFormSubmitShortcut,
} from '@spree/dashboard-ui'
import { createFileRoute, useRouter } from '@tanstack/react-router'
import { useEffect, useState } from 'react'
import { FormProvider, useForm, useWatch } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import {
  CustomFieldsInlineCard,
  customFieldsAllowSubmit,
} from '../../../../components/spree/custom-fields/custom-fields-inline'
import '../../../../components/spree/custom-fields/register'
import { MediaRichTextEditor } from '../../../../components/spree/media-rich-text-editor'
import { MissingPriceAlert } from '../../../../components/spree/products/missing-price-alert'
import { ProductCustomFieldsProvider } from '../../../../components/spree/products/product-custom-fields-provider'
import { ProductReviewActions } from '../../../../components/spree/products/product-review-actions'
import { ProductSellerCard } from '../../../../components/spree/products/product-seller-card'
import { PublishingCard } from '../../../../components/spree/publishing-card'
import { StockHistoryDialog } from '../../../../components/spree/stock-history-card'
import { ResourceTranslationsCard } from '../../../../components/spree/translations/resource-translations-card'
import { useDeleteProduct, useProduct, useUpdateProduct } from '../../../../hooks/use-product'
import { useProductMedia } from '../../../../hooks/use-product-media'

// Purchasable attributes (sku, barcode, prices, weight, dimensions, stock,
// track_inventory) live on variants in API v3. The product form no longer
// exposes top-level master fields; see docs/plans/6.0-remove-master-variant.md.

export const Route = createFileRoute('/_authenticated/$storeId/products/$productId')({
  component: ProductDetailPage,
})

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function ProductDetailPage() {
  const { t } = useTranslation()
  const { productId } = Route.useParams()
  const { data: product, isLoading, error, refetch } = useProduct(productId)

  if (isLoading) return <ProductSkeleton />
  if (error || !product) {
    return (
      <ErrorState
        title={t('admin.errors.failed_to_load_product')}
        error={error as Error | undefined}
        onRetry={() => refetch()}
      />
    )
  }

  return <ProductForm product={product as Product} />
}

// ---------------------------------------------------------------------------
// Form
// ---------------------------------------------------------------------------

function ProductForm({ product }: { product: Product }) {
  const { t } = useTranslation()
  const { productId, storeId } = Route.useParams()
  const router = useRouter()
  const updateProduct = useUpdateProduct()
  const deleteProduct = useDeleteProduct()
  const commitRemovedMedia = useCommitRemovedProductMedia(productId)
  const {
    data: mediaResponse,
    refetch: refetchMedia,
    isFetching: mediaRefetching,
    isRefetchError: mediaRefetchFailed,
  } = useProductMedia(productId)
  // Same query as the page's, read here for its refetch state only.
  const { isFetching: productRefetching } = useProduct(productId)

  const mediaItems = mediaResponse?.data

  const form = useForm<ProductFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(productFormSchema) as any,
    // Extension form values ride along: fields registered via
    // `formFields.register('product', …)` hydrate from the fetched product
    // and flow into the PATCH payload through the loose schema.
    defaultValues: {
      ...productToFormValues(product, mediaItems),
      ...extensionFormValues('product', product),
    },
  })

  const selectedProductTypeId = form.watch('product_type_id')

  const formStatus = useWatch({ control: form.control, name: 'status' }) ?? product?.status
  const assignableVariants = useAssignableVariants(form.control, product.variants)
  // Set on a successful save or a discard; settles the Variants card's pending removals.
  const [variantsSettled, setVariantsSettled] = useState<SettledVariants | null>(null)

  // Reset the form whenever the source data changes — product itself (PATCH
  // refetch) and media (separate query). Both queries invalidate on save so
  // the reset cycle naturally re-hydrates with persisted state.
  //
  // Skip the reset if the form is currently dirty: a background refetch
  // (window focus, query invalidation triggered by an unrelated mutation
  // like deleting a media item) would otherwise overwrite the merchant's
  // unsaved edits. After the save round-trip itself, RHF's submission
  // already cleared isDirty, so the post-save refetch still re-hydrates.
  //
  // Also wait while the product or its media is refetching (a retry
  // included): after a save the media list can land first, and resetting
  // then would pair it with the pre-save product and put the old values
  // back. The effect re-runs once both queries settle.
  //
  // A failed media refetch leaves the pre-save list cached, and refilling
  // from it would drop new uploads and library picks — so the form keeps its
  // own media then, while the product's server-assigned values (variant ids,
  // slugs) still land.
  useEffect(() => {
    if (form.formState.isDirty || productRefetching || mediaRefetching) return
    const values = {
      ...productToFormValues(product, mediaItems),
      ...extensionFormValues('product', product),
    }
    form.reset(mediaRefetchFailed ? { ...values, media: form.getValues('media') } : values)
  }, [product, mediaItems, productRefetching, mediaRefetching, mediaRefetchFailed, form])

  // Media-only hydration that bypasses the isDirty guard for the
  // already-empty case. Scenario: page mounts with mediaResponse still
  // in flight → form.media is `[]` baseline → merchant edits a different
  // card (status, name, etc.) → isDirty flips true → mediaResponse
  // resolves → main effect skips the reset → form.media stays `[]`
  // permanently, so the MediaCard renders blank even though the product
  // has assets. Fix: when mediaItems arrives AND form.media is still
  // empty AND nothing the merchant did has dirtied the media field, paint
  // the persisted assets in. `shouldDirty: false` so we don't flip dirty.
  useEffect(() => {
    if (!mediaItems || mediaItems.length === 0) return
    const current = form.getValues('media') ?? []
    if (current.length > 0) return
    if (form.formState.dirtyFields?.media) return
    form.setValue(
      'media',
      mediaItems.map((media, index) => mediaToFormValues(media, index)),
      { shouldDirty: false },
    )
  }, [mediaItems, form])

  const onSubmit = async (submitted: ProductFormValues) => {
    if (!(await customFieldsAllowSubmit(form))) return
    // Media and variant rows get their extension fields back from live form
    // state, which the parse behind `submitted` stripped.
    // Removals the Variants card queues after this point are not in this save.
    const submittedAt = performance.now()
    const data = withExtensionRowValues('product', submitted, form.getValues())
    const { variants, media, removed_media_ids: removedMediaIds, ...rest } = data
    // Extension fields come from live form state: the Zod parse behind
    // `data` strips keys the first-party schema doesn't know.
    const extensionValues = extensionSubmitValues('product', form)
    // `description` rides through as HTML — the editor's output is what the
    // column stores; the API reads it back as plain text plus `description_html`.
    const payload = omitUnchangedListFields(
      { ...rest, ...extensionValues },
      form.formState.dirtyFields,
    )

    if (variants && variants.length > 0) {
      const variantsForSave = prepareVariantsTaxForProductSave(
        variants,
        rest.tax_category_id as string | null | undefined,
      )
      payload.variants = variantsForSave.map((v, i) => variantToWirePayload(v, i))
    }

    // Strip UI-only fields and ship media inline. The server upserts by id
    // (alt/position/variant_ids), creates new entries from signed_id, and
    // leaves omitted persisted items alone — the files the merchant removed
    // are deleted through the media DELETE endpoint once this save succeeds.
    if (media && media.length > 0) {
      payload.media = media.map(
        (
          {
            previewUrl,
            fullPreviewUrl,
            posterUrl,
            videoUrl,
            downloadUrl,
            uploadId,
            filename,
            ...rest
          },
          i,
        ) => ({
          ...rest,
          position: i + 1,
        }),
      )
    }

    try {
      await updateProduct.mutateAsync({ id: productId, ...payload })
      const failedDeletes = await commitRemovedMedia(removedMediaIds)
      if (failedDeletes > 0) {
        toastManager.add({ type: 'error', title: t('admin.errors.failed_to_delete') })
      }
      // Re-baseline the form to the just-submitted values so isDirty flips
      // to false BEFORE the post-save refetch lands. The dirty-skip in the
      // hydration effect would otherwise keep isDirty true forever (since
      // we then skip the refetch's reset).
      //
      // Strip the file-transport keys from baseline media so a second save
      // can't re-ship them and create a duplicate — `signed_id` would
      // re-attach the upload, `source_media_id` would place the library file
      // a second time. Previews stay, so tiles keep their image meanwhile.
      const baseline: ProductFormValues = {
        ...data,
        // `data` is the parsed (extension-stripped) shape — put extension
        // values back so the reset doesn't blank their inputs pre-refetch.
        ...extensionValues,
        removed_media_ids: [],
        media: (data.media ?? []).map(
          ({ signed_id: _sid, source_media_id: _smid, poster_signed_id: _psid, ...rest }) => rest,
        ),
      }
      form.reset(baseline)
      setVariantsSettled({ before: submittedAt })

      // New uploads and library picks gain their ids only in the persisted
      // list. The save's own invalidation refetch can land while the form is
      // still dirty — the hydration effect skips it, and an identical later
      // refetch never re-runs that effect — so read it here. Applied only if
      // the merchant hasn't touched media since, and only from a successful
      // read: a failed refetch keeps the stale list in `data`.
      const mediaRefetch = await refetchMedia()
      if (mediaRefetch.status === 'success' && !form.formState.dirtyFields.media) {
        form.resetField('media', {
          defaultValue: mediaRefetch.data.data.map((media, index) =>
            mediaToFormValues(media, index),
          ),
        })
      }
      toastManager.add({ type: 'success', title: t('admin.messages.product_saved') })
    } catch (err) {
      if (mapSpreeErrorsToForm(err, form.setError)) return
      if (err instanceof SpreeError) throw err
      toastManager.add({ type: 'error', title: t('admin.errors.failed_to_save') })
    }
  }

  useFormSubmitShortcut(form, onSubmit)

  const handleDelete = async () => {
    try {
      await deleteProduct.mutateAsync(productId)
      toastManager.add({ type: 'success', title: t('admin.messages.product_deleted') })
      await router.navigate({
        to: '/$storeId/products',
        params: { storeId },
        search: { filters: [], columns: [] },
      })
    } catch {
      toastManager.add({ type: 'error', title: t('admin.errors.failed_to_delete') })
    }
  }

  return (
    // FormProvider exposes the form to slot widgets: a `product.*` extension
    // (the page columns, the media and variant sheets) binds inputs via
    // `useHostForm()` and they persist through this form's Save — no
    // widget-owned save cycle.
    <FormProvider {...form}>
      <form onSubmit={form.handleSubmit(onSubmit)}>
        {form.formState.errors.root?.message && (
          <p className="text-base text-destructive" role="alert">
            {form.formState.errors.root.message}
          </p>
        )}
        <ResourceLayout
          header={
            <PageHeader
              title={product.name}
              backTo="products"
              badges={<StatusBadge status={product.status} />}
              actions={
                <FormActions
                  form={form}
                  saveLabel={t('admin.products.save_label')}
                  onDiscard={() => {
                    form.reset()
                    setVariantsSettled({ before: Number.POSITIVE_INFINITY })
                  }}
                />
              }
              resource={product}
              onDelete={handleDelete}
              deleteConfirmMessage={t('admin.products.delete_confirm')}
              deleteLabel={t('admin.products.delete_label')}
              endpoint={`/api/v3/admin/products/${productId}`}
            />
          }
          main={
            <>
              <GeneralCard form={form} descriptionEditor={MediaRichTextEditor} />
              {/* Media before variants, so a variant's image square points back
                  at a gallery already on screen above it. */}
              <MediaCard productId={productId} variants={assignableVariants} form={form} />
              <VariantsCard
                form={form}
                settled={variantsSettled}
                saving={updateProduct.isPending}
              />
              <PricesCard form={form} productName={product.name} />
              <InventoryCard
                form={form}
                stockLocationHref={(id) =>
                  `/${storeId}/settings/stock-locations?edit=${encodeURIComponent(id)}`
                }
                // Why the on-hand numbers are what they are. Across every
                // variant, because that is the question a merchant asks on a
                // product page (docs/plans/6.0-inventory-operations.md).
                actions={
                  <StockHistoryDialog
                    variantIds={assignableVariants.map((variant) => variant.id)}
                  />
                }
              />
              <DigitalAssetsCard productId={productId} variants={assignableVariants} />
              <ResourceTranslationsCard resourceType="product" resourceId={productId} />
              <ProductCustomFieldsProvider form={form} productTypeId={selectedProductTypeId}>
                <CustomFieldsInlineCard />
              </ProductCustomFieldsProvider>
              <RecordMetadataCard
                metadata={product.metadata}
                externalReferences={product.external_references}
              />
              <Slot name="product.form_main" context={{ product, mode: 'edit' }} />
            </>
          }
          sidebar={
            <>
              <ProductSellerCard product={product} />
              <StatusCard
                form={form}
                reviewActions={
                  // The form's status, not the record's: StatusCard decides
                  // whether to render these from the same value, and reading
                  // a different one left the buttons up against a product
                  // that had already been approved.
                  <ProductReviewActions
                    productId={productId}
                    status={formStatus ?? ''}
                    hasUnsavedChanges={form.formState.isDirty}
                  />
                }
              />
              <PublishingCard
                form={form}
                name="publications"
                statusField="status"
                notice={<MissingPriceAlert form={form} />}
              />
              <MarketAvailabilityCard form={form} />
              <CategorizationCard form={form} />
              <GiftCardCard form={form} locked={!!product.sold} />
              <TaxCard form={form} />
              <SEOCard form={form} product={product} />
              <Slot name="product.form_sidebar" context={{ product, mode: 'edit' }} />
            </>
          }
        />
      </form>
    </FormProvider>
  )
}

// ---------------------------------------------------------------------------
// Loading skeleton
// ---------------------------------------------------------------------------

function ProductSkeleton() {
  return (
    <div className="flex flex-col gap-6">
      {/* Mirrors PageHeader: the name on its own line, the status below it. */}
      <div className="flex items-start gap-3">
        <Skeleton className="size-8 shrink-0 rounded-lg" />
        {/* Yields width to the actions rather than pushing them off a narrow
            viewport, which is what the real header does. */}
        <div className="flex min-w-0 flex-1 flex-col gap-1">
          <Skeleton className="h-8 w-full max-w-48" />
          <Skeleton className="h-5 w-20 rounded-md" />
        </div>
        <div className="flex shrink-0 items-center gap-2">
          <Skeleton className="h-8 w-20 rounded-lg" />
          <Skeleton className="h-8 w-16 rounded-lg" />
        </div>
      </div>
      <div className="grid grid-cols-12 gap-6">
        <div className="col-span-12 lg:col-span-8 flex flex-col gap-6">
          <Skeleton className="h-72 w-full rounded-xl" />
          <Skeleton className="h-48 w-full rounded-xl" />
          <Skeleton className="h-40 w-full rounded-xl" />
          <Skeleton className="h-40 w-full rounded-xl" />
          <Skeleton className="h-52 w-full rounded-xl" />
        </div>
        <div className="col-span-12 lg:col-span-4 flex flex-col gap-6">
          <Skeleton className="h-56 w-full rounded-xl" />
          <Skeleton className="h-40 w-full rounded-xl" />
          <Skeleton className="h-52 w-full rounded-xl" />
          <Skeleton className="h-24 w-full rounded-xl" />
        </div>
      </div>
    </div>
  )
}
