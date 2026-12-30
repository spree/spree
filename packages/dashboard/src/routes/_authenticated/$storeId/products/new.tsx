import { zodResolver } from '@hookform/resolvers/zod'
import { type ProductCreateParams, SpreeError } from '@spree/admin-sdk'
import {
  CategorizationCard,
  extensionFormValues,
  extensionRowValues,
  extensionSubmitValues,
  GeneralCard,
  GiftCardCard,
  InventoryCard,
  isPlaceholderDefaultVariant,
  MarketAvailabilityCard,
  MediaCard,
  mapSpreeErrorsToForm,
  newProductFormDefaults,
  PageHeader,
  PricesCard,
  type ProductFormValues,
  prepareVariantsTaxForProductSave,
  productFormSchema,
  ReturnsCard,
  SEOCard,
  Slot,
  StatusCard,
  TaxCard,
  type VariantFormValues,
  VariantsCard,
  variantToWirePayload,
  withExtensionRowValues,
} from '@spree/dashboard-core'
import {
  FormActions,
  ResourceLayout,
  toastManager,
  useFormSubmitShortcut,
} from '@spree/dashboard-ui'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useState } from 'react'
import { FormProvider, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import {
  CustomFieldsInlineCard,
  customFieldsAllowSubmit,
} from '../../../../components/spree/custom-fields/custom-fields-inline'
import { MediaRichTextEditor } from '../../../../components/spree/media-rich-text-editor'
import { DigitalFilesFormCard } from '../../../../components/spree/products/digital-files-form-card'
import { MissingPriceAlert } from '../../../../components/spree/products/missing-price-alert'
import { ProductCustomFieldsProvider } from '../../../../components/spree/products/product-custom-fields-provider'
import { PublishingCard } from '../../../../components/spree/publishing-card'
import { useCreateProduct } from '../../../../hooks/use-product'

export const Route = createFileRoute('/_authenticated/$storeId/products/new')({
  component: NewProductPage,
})

function NewProductPage() {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const navigate = useNavigate()
  const create = useCreateProduct()
  // Bumped on a discard; settles the Variants card's pending removals.
  const [variantsSettled, setVariantsSettled] = useState(0)

  const form = useForm<ProductFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(productFormSchema) as any,
    // Extension fields seed their blank value (`from(null)`) on create.
    defaultValues: { ...newProductFormDefaults(), ...extensionFormValues('product', null) },
  })

  const onSubmit = async (submitted: ProductFormValues) => {
    if (!(await customFieldsAllowSubmit(form))) return
    // Before the placeholder variant is filtered out below, so row `i` of the
    // parse still lines up with row `i` of the form.
    const data = withExtensionRowValues('product', submitted, form.getValues())
    // `removed_media_ids` is UI-only: the edit page commits it after saving,
    // and a product being created has nothing to remove.
    const {
      variants,
      custom_fields,
      media,
      digital_assets,
      removed_media_ids: _removedMediaIds,
      ...rest
    } = data

    // Strip the placeholder default variant if the merchant didn't touch it.
    // Spree::Product#variants= auto-creates the canonical default variant
    // server-side when none is provided. Any variant with options, SKU,
    // prices, stock_levels or a plugin's field survives as merchant intent.
    const hasExtensionValues = (variant: VariantFormValues) =>
      Object.keys(extensionRowValues('product.variant', variant)).length > 0
    const meaningful = (variants ?? []).filter(
      (v) => !isPlaceholderDefaultVariant(v) || hasExtensionValues(v),
    )

    const payload: ProductCreateParams = {
      ...(rest as ProductCreateParams),
      // Extension fields come from live form state — the Zod parse behind
      // `data` strips keys the first-party schema doesn't know.
      ...extensionSubmitValues('product', form),
    }
    // Only ship custom_fields when there are some — empty arrays are noise
    // and Spree::HasCustomFields#custom_fields= already no-ops on empty input.
    if (custom_fields && custom_fields.length > 0) {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      ;(payload as any).custom_fields = custom_fields
    }

    // Pre-save media uploads: strip the UI-only fields and ship inline.
    // The server's Product#media= setter attaches each blob via signed_id
    // after the product is created (deferred to after_save).
    if (media && media.length > 0) {
      payload.media = media.map(
        ({ previewUrl, posterUrl, videoUrl, uploadId, filename, ...rest }, i) => ({
          ...rest,
          position: i + 1,
        }),
      )
    }

    // Pre-save digital files: strip the UI-only fields (filename/byteSize are
    // display-only, uploadId is a client key) and ship each signed_id. The
    // server's Product#digital_assets= attaches them to the default variant
    // after the product is created.
    if (digital_assets && digital_assets.length > 0) {
      payload.digital_assets = digital_assets.map(({ signed_id }) => ({ signed_id }))
    }

    // For simple products (single variant with no options) the merchant
    // doesn't realise a default variant is auto-created server-side. Two routes:
    //
    // - Prices only (no SKU/weight/dimensions/stock/track_inventory edits):
    //   lift to the product-level `prices` key. `Spree::Product#prices=`
    //   forwards to the default variant. Shipping a no-options variant inline
    //   alongside the auto-created default variant would create a duplicate
    //   variant (apply_variants always builds a fresh variant
    //   for entries without an id).
    //
    // - Any variant-only data: ship the variant inline. The backend's
    //   `Product#variants=` builds the variant carrying every
    //   field — including prices — so we MUST NOT also ship top-level
    //   `prices` (would double-record the price on both the default variant
    //   and the inline variant).
    const productTaxCategoryId = rest.tax_category_id as string | null | undefined
    const meaningfulForTax = prepareVariantsTaxForProductSave(meaningful, productTaxCategoryId)

    const isSingleOptionlessVariant =
      meaningfulForTax.length === 1 && meaningfulForTax[0].options.length === 0
    if (isSingleOptionlessVariant) {
      const v = meaningfulForTax[0]
      // Mirrors isPlaceholderDefaultVariant — any variant-only field the
      // merchant edited should ride inline so the backend's apply_variants
      // upserts onto the default variant rather than leaving the field at its
      // default.
      const hasVariantOnlyData =
        hasExtensionValues(v) ||
        v.sku != null ||
        v.barcode != null ||
        !!v.cost_price ||
        v.cost_currency != null ||
        v.weight != null ||
        v.height != null ||
        v.width != null ||
        v.depth != null ||
        v.weight_unit != null ||
        v.dimensions_unit != null ||
        v.tax_category_id != null ||
        v.hs_code != null ||
        v.country_of_origin != null ||
        v.customs_description != null ||
        !!v.minimum_order_quantity ||
        !!v.order_multiple ||
        v.purchase_unit != null ||
        !!v.units_per_carton ||
        !!v.cartons_per_pallet ||
        v.carton_weight != null ||
        v.carton_package_type_id != null ||
        v.track_inventory === false ||
        v.preorderable === true ||
        v.preorder_ships_at != null ||
        v.backorder_limit != null ||
        v.returnable != null ||
        (v.stock_levels?.length ?? 0) > 0
      if (hasVariantOnlyData) {
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        ;(payload as any).variants = [variantToWirePayload(v, 0)]
      } else if (v.prices?.length) {
        // Top-level `prices` shorthand (simple product). Amounts are already
        // canonical — the price editor normalizes on commit.
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        ;(payload as any).prices = v.prices.filter((p) => p.currency != null)
      }
    } else if (meaningfulForTax.length > 0) {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      ;(payload as any).variants = meaningfulForTax.map((v, i) => variantToWirePayload(v, i))
    }

    try {
      const product = await create.mutateAsync(payload)
      toastManager.add({ type: 'success', title: t('admin.pages.products.new.create_succeeded') })
      // Replace history rather than pushing — otherwise the edit page's back
      // button lands the merchant back on the (now-stale) new product form.
      navigate({
        to: '/$storeId/products/$productId',
        params: { storeId, productId: product.id },
        replace: true,
      })
    } catch (err) {
      if (mapSpreeErrorsToForm(err, form.setError)) return
      if (err instanceof SpreeError) throw err
      toastManager.add({ type: 'error', title: t('admin.pages.products.new.create_failed') })
    }
  }

  useFormSubmitShortcut(form, onSubmit)

  return (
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
              title={t('admin.pages.products.new.title')}
              subtitle={t('admin.pages.products.new.description')}
              backTo="products"
              actions={
                <FormActions
                  form={form}
                  saveLabel={t('admin.pages.products.new.save_label')}
                  onDiscard={() => {
                    form.reset()
                    setVariantsSettled((n) => n + 1)
                  }}
                />
              }
            />
          }
          main={
            <>
              <GeneralCard form={form} descriptionEditor={MediaRichTextEditor} />
              {/* Form-backed media uploader — files are uploaded to ActiveStorage
                pre-save and their signed_ids ride the product POST. */}
              <MediaCard form={form} />
              <VariantsCard form={form} seedFromType settled={variantsSettled} />
              <PricesCard
                form={form}
                productName={form.watch('name') || t('admin.pages.products.new.title')}
              />
              <InventoryCard form={form} />
              <DigitalFilesFormCard form={form} />
              <ProductCustomFieldsProvider
                form={form}
                productTypeId={form.watch('product_type_id')}
              >
                <CustomFieldsInlineCard />
              </ProductCustomFieldsProvider>
              <Slot name="product.form_main" context={{ product: undefined, mode: 'new' }} />
            </>
          }
          sidebar={
            <>
              <StatusCard form={form} />
              <PublishingCard
                form={form}
                name="publications"
                statusField="status"
                seed="default"
                notice={<MissingPriceAlert form={form} />}
              />
              <MarketAvailabilityCard form={form} />
              <CategorizationCard form={form} />
              <GiftCardCard form={form} />
              <TaxCard form={form} />
              <ReturnsCard form={form} />
              <SEOCard form={form} />
              <Slot name="product.form_sidebar" context={{ product: undefined, mode: 'new' }} />
            </>
          }
        />
      </form>
    </FormProvider>
  )
}
