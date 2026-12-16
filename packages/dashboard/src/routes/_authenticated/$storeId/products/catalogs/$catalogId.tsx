import { zodResolver } from '@hookform/resolvers/zod'
import type { Catalog, CatalogProduct } from '@spree/admin-sdk'
import type { PanelImport } from '@spree/dashboard-core'
import {
  adminClient,
  extensionFormValues,
  extensionSubmitValues,
  mapSpreeErrorsToForm,
  PageHeader,
  RecordMetadataCard,
  Slot,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import {
  ActiveBadge,
  Alert,
  AlertDescription,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  ErrorState,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  mergeExtraColumns,
  ResourceLayout,
  Textarea,
  useConfirm,
} from '@spree/dashboard-ui'
import { CircleAlertIcon, PauseIcon, PlayIcon, TableIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useEffect, useRef, useState } from 'react'
import { FormProvider, type UseFormReturn, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { CatalogAudienceCard } from '../../../../../components/spree/catalog-audience'
import {
  catalogPriceColumns,
  catalogVariantRows,
} from '../../../../../components/spree/catalog-price-columns'
import { CatalogPricingFields } from '../../../../../components/spree/catalog-pricing-fields'
import {
  CatalogTermsCard,
  catalogTermColumns,
  savedTermLookup,
  stagedTermsHaveErrors,
  stagedTermsToParams,
} from '../../../../../components/spree/catalog-terms-card'
import { DeferredProductMembershipCard } from '../../../../../components/spree/deferred-product-membership-card'
import { ImportWizardDialog } from '../../../../../components/spree/imports/import-wizard-dialog'
import {
  importWizardSearchSchema,
  useImportWizardSearch,
} from '../../../../../components/spree/imports/import-wizard-search'
import {
  ProductMembershipStagingProvider,
  useProductMembershipStaging,
} from '../../../../../components/spree/product-membership-staging'
import { ResourceDetailSkeleton } from '../../../../../components/spree/route-pending'
import {
  listCatalogProductsPage,
  useActivateCatalog,
  useCatalog,
  useCatalogProducts,
  useDeactivateCatalog,
  useDeleteCatalog,
  useSaveCatalog,
} from '../../../../../hooks/use-catalogs'
import type { AssignmentEntry } from '../../../../../schemas/catalog'
import {
  CATALOG_DEFAULTS,
  type CatalogFormValues,
  catalogFormSchema,
  catalogPricingValues,
  catalogValuesToParams,
} from '../../../../../schemas/catalog'

/** One catalog: its assortment, pricing and the audiences that see it. */
export const Route = createFileRoute('/_authenticated/$storeId/products/catalogs/$catalogId')({
  validateSearch: importWizardSearchSchema,
  component: CatalogDetailPage,
})

function CatalogDetailPage() {
  const { t } = useTranslation()
  const { catalogId } = Route.useParams()
  const { data: catalog, isLoading, error, refetch } = useCatalog(catalogId)

  if (isLoading) return <ResourceDetailSkeleton />
  if (error || !catalog) {
    return (
      <ErrorState
        title={t('admin.catalogs.detail.load_error')}
        error={error as Error | undefined}
        onRetry={() => refetch()}
      />
    )
  }

  return <CatalogBody key={catalog.id} catalog={catalog} />
}

/**
 * The whole page is one form, saved from the header: catalog settings and
 * the staged assortment changes flush together, so removing a product is
 * not final until Save — the same model as the price list editor.
 * Assignments stay immediate (their dialog is its own explicit commit).
 */
function CatalogBody({ catalog }: { catalog: Catalog }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const navigate = useNavigate()
  const { permissions } = usePermissions()
  const deleteMutation = useDeleteCatalog()
  const wizard = useImportWizardSearch(Route.useSearch())
  const saveMutation = useSaveCatalog(catalog.id)

  const canEdit = permissions.can('update', Subject.Catalog)

  // The pricing as last saved, not as currently selected: switching away from
  // hand-entered prices has to clear them, and an untouched ladder must not
  // be resent. Advanced on every successful save rather than only when the
  // refetch lands, so a second save made before it arrives is not compared
  // against a ladder the server no longer holds.
  const [savedPricing, setSavedPricing] = useState(() => catalogPricingValues(catalog.price_list))
  // Owned here so the pricing card and the assortment rows open the same
  // spreadsheet — pricing an assortment is an action on those rows too.
  const [priceEditorOpen, setPriceEditorOpen] = useState(false)
  const activate = useActivateCatalog(catalog.id)
  const deactivate = useDeactivateCatalog(catalog.id)
  const confirm = useConfirm()

  const form = useForm<CatalogFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(catalogFormSchema) as any,
    defaultValues: { ...CATALOG_DEFAULTS, ...extensionFormValues('catalog', null) },
  })

  const pricingMode = form.watch('pricing_mode')

  // Hydrate (and re-baseline after save) from the source row, unless the
  // merchant has unsaved edits in flight: entering prices refetches the
  // catalog mid-edit, and an unguarded reset would drop both the settings
  // being typed and any staged product changes. A different catalog (the route reuses
  // this form across ids) always resets.
  const hydratedId = useRef<string | null>(null)
  useEffect(() => {
    const loadedPricing = catalogPricingValues(catalog.price_list)
    setSavedPricing(loadedPricing)
    if (form.formState.isDirty && hydratedId.current === catalog.id) return
    hydratedId.current = catalog.id
    form.reset({
      name: catalog.name,
      description: catalog.description ?? '',
      minimum_order_quantity: catalog.minimum_order_quantity?.toString() ?? '',
      order_multiple: catalog.order_multiple?.toString() ?? '',
      assignments: (catalog.assignments ?? []).map((assignment) => ({
        id: assignment.id,
        assignable_type: assignment.assignable_type as AssignmentEntry['assignable_type'],
        assignable_id: assignment.assignable_id,
        assignable_name: assignment.assignable_name,
      })),
      order_minimums: (catalog.order_minimums ?? []).map((minimum) => ({
        id: minimum.id,
        currency: minimum.currency,
        amount: minimum.amount,
      })),
      ...loadedPricing,
      staged_products: { adds: [], removes: [] },
      // Not seeded from the server: terms arrive on the assortment rows, a
      // page at a time, so the form holds only what the merchant edits. A
      // form seeded per page would send one page's terms as the whole set
      // and clear every other page's (docs/plans/6.0-volume-pricing.md).
      staged_terms: {},
      ...extensionFormValues('catalog', catalog),
    })
  }, [catalog, form])

  // Both directions confirm: activating starts showing an audience prices they
  // were not seeing, and deactivating takes them away. Whole keys rather than
  // a built template — a literal spanning a union of prefixes exhausts the
  // checker's relation cache against i18next's key union.
  async function handleActivation() {
    const ok = catalog.active
      ? await confirm({
          title: t('admin.catalogs.deactivate_confirm.title'),
          message: t('admin.catalogs.deactivate_confirm.message', { name: catalog.name }),
          confirmLabel: t('admin.catalogs.actions.deactivate'),
        })
      : await confirm({
          title: t('admin.catalogs.activate_confirm.title'),
          message: t('admin.catalogs.activate_confirm.message', { name: catalog.name }),
          confirmLabel: t('admin.catalogs.actions.activate'),
        })
    if (!ok) return

    if (catalog.active) {
      deactivate.mutate()
    } else {
      activate.mutate()
    }
  }

  async function handleDelete() {
    await deleteMutation.mutateAsync(catalog.id)
    navigate({ to: '/$storeId/products/catalogs', params: { storeId } })
  }

  async function handleSave(values: CatalogFormValues) {
    // Refused here rather than normalized away: an unusable cell would be
    // sent as null, which the API reads as "clear this override", so the
    // merchant's rule would disappear instead of being corrected.
    if (stagedTermsHaveErrors(values.staged_terms ?? {})) {
      form.setError('root', { message: t('admin.catalogs.terms.validation.fix_terms') })
      return
    }

    // Read before any reset — extension values live in raw form state (the
    // Zod parse behind `values` strips keys the schema doesn't know).
    const extensionValues = extensionSubmitValues('catalog', form)

    try {
      // A product on its way out takes its terms with it, so its cells are
      // dropped rather than sent — the save would otherwise re-create rows
      // the removal just cleared.
      const removed = new Set(values.staged_products.removes)
      const terms = Object.fromEntries(
        Object.entries(values.staged_terms ?? {}).filter(([productId]) => !removed.has(productId)),
      )

      await saveMutation.mutateAsync({
        attributes: { ...catalogValuesToParams(values, savedPricing), ...extensionValues },
        addProductIds: values.staged_products.adds.map((product) => product.id),
        removeProductIds: values.staged_products.removes,
        quantityRules: stagedTermsToParams(terms),
      })
      setSavedPricing({
        pricing_mode: values.pricing_mode,
        adjustment_direction: values.adjustment_direction,
        adjustment_magnitude: values.adjustment_magnitude ?? '',
        adjust_compare_at: values.adjust_compare_at,
        minimum_quantity: values.minimum_quantity ?? '',
        adjustment_tiers: values.adjustment_tiers,
      })
      form.reset({ ...values, ...extensionValues, staged_products: { adds: [], removes: [] } })
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <ProductMembershipStagingProvider form={form} name="staged_products">
      {/* FormProvider exposes the form to `catalog.form_sidebar` widgets, so
          inputs bound via `useHostForm()` save with this page. */}
      <FormProvider {...form}>
        <form onSubmit={form.handleSubmit(handleSave)}>
          <ResourceLayout
            header={
              <PageHeader
                title={catalog.name}
                badges={
                  <ActiveBadge
                    active={catalog.active}
                    activeLabel={t('admin.common.active')}
                    inactiveLabel={t('admin.common.inactive')}
                  />
                }
                backTo="products/catalogs"
                resource={{ id: catalog.id }}
                jsonPreview={{
                  title: `Catalog ${catalog.name}`,
                  fetch: () =>
                    adminClient.catalogs.get(catalog.id, {
                      expand: ['assignments', 'price_list', 'price_list.price_rules'],
                    }),
                  endpoint: `/api/v3/admin/catalogs/${catalog.id}`,
                }}
                onDelete={permissions.can('destroy', Subject.Catalog) ? handleDelete : undefined}
                deleteLabel={t('admin.catalogs.detail.delete_label')}
                deleteConfirmTitle={t('admin.catalogs.delete_confirm.title')}
                deleteConfirmMessage={t('admin.catalogs.delete_confirm.message', {
                  name: catalog.name,
                })}
                actions={
                  canEdit ? (
                    <>
                      {/* Going live sits beside Save rather than in the form:
                        it is an act on the catalog, not a field of it, so it
                        neither waits for a Save nor is undone by a Discard.
                        Pricing is offered on the assortment rows instead —
                        that is where the products being priced are. */}
                      <Button
                        type="button"
                        variant="outline"
                        disabled={activate.isPending || deactivate.isPending}
                        onClick={handleActivation}
                      >
                        {catalog.active ? (
                          <PauseIcon className="size-4" />
                        ) : (
                          <PlayIcon className="size-4" />
                        )}
                        {catalog.active
                          ? t('admin.catalogs.actions.deactivate')
                          : t('admin.catalogs.actions.activate')}
                      </Button>
                      <Button
                        type="submit"
                        disabled={form.formState.isSubmitting || !form.formState.isDirty}
                      >
                        {form.formState.isSubmitting
                          ? t('admin.actions.saving')
                          : t('admin.actions.save')}
                      </Button>
                    </>
                  ) : undefined
                }
              />
            }
            main={
              <>
                {form.formState.errors.root?.message && (
                  <Alert variant="destructive">
                    <CircleAlertIcon />
                    <AlertDescription>{form.formState.errors.root.message}</AlertDescription>
                  </Alert>
                )}
                <DeferredProductMembershipCard
                  parentId={catalog.id}
                  storeId={storeId}
                  canEdit={canEdit}
                  useProducts={useCatalogProducts}
                  listMembersPage={listCatalogProductsPage}
                  translationNamespace="admin.catalogs"
                  // What the agreement charges and what it demands, on the rows
                  // the merchant already curates. A product this catalog lists
                  // but does not price is only visible if the two sit together
                  // (docs/plans/6.0-catalog-agreement-rework.md).
                  // Pricing belongs on the rows being priced, not only in the
                  // card that names the mode.
                  headerActions={
                    canEdit && catalog.price_list && pricingMode === 'fixed' ? (
                      <Button
                        type="button"
                        size="sm"
                        variant="outline"
                        onClick={() => setPriceEditorOpen(true)}
                      >
                        <TableIcon className="size-4" />
                        {t('admin.catalogs.edit_prices_cta')}
                      </Button>
                    ) : undefined
                  }
                  // Each variant priced on its own row: a product's variants can
                  // be priced differently and carry different ladders
                  // (docs/plans/6.0-volume-pricing.md).
                  renderSubRows={(products) =>
                    catalogVariantRows<CatalogProduct>({
                      products,
                      variantsOf: (product) => product.catalog_variants,
                    })
                  }
                  extraColumns={(products) =>
                    mergeExtraColumns(
                      catalogPriceColumns({
                        headers: {
                          price: t('admin.catalogs.prices.column_price'),
                          source: t('admin.catalogs.prices.column_source'),
                        },
                      }),
                      catalogTermColumns({
                        form,
                        canEdit,
                        savedTermFor: savedTermLookup(products),
                        headers: {
                          // Short column headers — the card's own title already
                          // says these are quantity terms. The full names stay as
                          // the inputs' accessible labels.
                          minimum: t('admin.catalogs.terms.column_minimum'),
                          multiple: t('admin.catalogs.terms.column_multiple'),
                          minimumLabel: t('admin.fields.minimum_order_quantity.label'),
                          multipleLabel: t('admin.fields.order_multiple.label'),
                          minimumHelp: t('admin.catalogs.terms.help.minimum'),
                          multipleHelp: t('admin.catalogs.terms.help.multiple'),
                          invalid: t('admin.catalogs.terms.validation.positive_integer'),
                          mixed: t('admin.catalogs.terms.mixed'),
                          defaultHint: t('admin.catalogs.terms.inherits'),
                        },
                      }),
                    )
                  }
                />
                <RecordMetadataCard metadata={catalog.metadata} />
              </>
            }
            sidebar={
              <>
                <CatalogSettingsCard form={form} canEdit={canEdit} />
                <CatalogPricingCard
                  catalog={catalog}
                  form={form}
                  canEdit={canEdit}
                  priceEditorOpen={priceEditorOpen}
                  onPriceEditorOpenChange={setPriceEditorOpen}
                  onImportCreated={(imp) => wizard.open(imp.id)}
                />
                <CatalogTermsCard form={form} canEdit={canEdit} />
                <CatalogAudienceCard form={form} canEdit={canEdit} />
                <Slot name="catalog.form_sidebar" context={{ catalog, canEdit }} />
              </>
            }
          />
        </form>
      </FormProvider>
      {/* The rows land in the list this catalog owns, but that list is not a
          page the merchant is sent to — it is left out of the price lists
          index on purpose. "View" comes back here instead. */}
      <ImportWizardDialog
        importId={wizard.importId}
        onClose={wizard.close}
        destination={{
          to: '/$storeId/products/catalogs/$catalogId',
          params: { catalogId: catalog.id },
        }}
      />
    </ProductMembershipStagingProvider>
  )
}

/**
 * What the agreement pays. Its own card rather than a field on the settings
 * card: pricing is the consequential half of a catalog, and burying it under
 * the name reads as an afterthought.
 */
function CatalogPricingCard({
  catalog,
  form,
  canEdit,
  priceEditorOpen,
  onPriceEditorOpenChange,
  onImportCreated,
}: {
  catalog: Catalog
  form: UseFormReturn<CatalogFormValues>
  canEdit: boolean
  priceEditorOpen: boolean
  onPriceEditorOpenChange: (open: boolean) => void
  onImportCreated: (imp: PanelImport) => void
}) {
  const { t } = useTranslation()
  // A product staged for removal still has its prices on the list until
  // Save, so the spreadsheet would invite pricing something on its way out.
  const { removes, dirty: stagedProducts } = useProductMembershipStaging()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.catalogs.detail.pricing')}</CardTitle>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          <CatalogPricingFields
            form={form}
            canEdit={canEdit}
            priceList={catalog.price_list}
            savedMode={catalogPricingValues(catalog.price_list).pricing_mode}
            excludeProductIds={removes}
            hasStagedProducts={stagedProducts}
            priceEditorOpen={priceEditorOpen}
            onPriceEditorOpenChange={onPriceEditorOpenChange}
            onImportCreated={onImportCreated}
          />
        </FieldGroup>
      </CardContent>
    </Card>
  )
}

function CatalogSettingsCard({
  form,
  canEdit,
}: {
  form: UseFormReturn<CatalogFormValues>
  canEdit: boolean
}) {
  const { t } = useTranslation()

  const { errors } = form.formState

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.catalogs.detail.settings')}</CardTitle>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          <Field>
            <FieldLabel htmlFor="catalog-name">{t('admin.fields.name.label')}</FieldLabel>
            <Input
              id="catalog-name"
              disabled={!canEdit}
              aria-invalid={!!errors.name || undefined}
              {...form.register('name')}
            />
            <FieldError errors={[errors.name]} />
          </Field>

          <Field>
            <FieldLabel htmlFor="catalog-description">
              {t('admin.fields.catalog.description.label')}
            </FieldLabel>
            <Textarea
              id="catalog-description"
              rows={3}
              disabled={!canEdit}
              placeholder={t('admin.fields.catalog.description.placeholder')}
              {...form.register('description')}
            />
            <FieldDescription>{t('admin.fields.catalog.description.help')}</FieldDescription>
          </Field>
        </FieldGroup>
      </CardContent>
    </Card>
  )
}
