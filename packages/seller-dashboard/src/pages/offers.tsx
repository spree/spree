import type { BulkAction, BulkActionOutcome, ResourceSearch } from '@spree/dashboard-core'
import { PageHeader, ResourcePickerSheet, ResourceTable, Subject } from '@spree/dashboard-core'
import { Button, toastManager, useRowClickBridge } from '@spree/dashboard-ui'
import { PlusIcon, SendIcon } from '@spree/dashboard-ui/icons'
import type { MasterProduct, Variant } from '@spree/seller-sdk'
import { useNavigate, useParams } from '@tanstack/react-router'
import { useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../api-client'
import '../tables/offers'

/**
 * This seller's offers on the marketplace's own products.
 *
 * A rail entry of its own rather than a tab on Products: the two are
 * different resources with different moves — a product this seller owns
 * outright is theirs to name and describe, while an offer is a price and a
 * condition against somebody else's listing
 * (docs/plans/6.0-seller-master-catalog-listings.md, Decision 11).
 */
export function OffersPage({ search }: { search: ResourceSearch }) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const navigate = useNavigate()
  const [pickerOpen, setPickerOpen] = useState(false)

  const open = (variantId: string) =>
    navigate({ to: '/$sellerId/offers/$variantId', params: { sellerId, variantId } })

  useRowClickBridge('data-offer-id', open)

  const bulkActions = useMemo<BulkAction<unknown>[]>(() => {
    // There is no bulk endpoint for offers: each submission is its own
    // review, so this loops the member action and counts what moved. Only
    // submit is offered — taking an offer down is a decision a seller makes
    // one listing at a time, on the offer's own page.
    const submitAction: BulkAction<unknown> = {
      key: 'submit-for-review',
      label: t('offers.submit_for_review'),
      icon: <SendIcon className="size-4" />,
      subject: Subject.Variant,
      confirm: {
        title: t('offers.bulk.submit_confirm_title'),
        message: t('offers.bulk.submit_confirm_description'),
        confirmLabel: t('offers.submit_for_review'),
      },
      run: async ({ ids }): Promise<BulkActionOutcome> => {
        const results = await Promise.allSettled(
          ids.map((id) => sellerClient().variants.submit(id)),
        )
        const submitted = results.filter((result) => result.status === 'fulfilled').length
        const failed = results.length - submitted

        // Nothing moved: the bar's error toast, not a success with a zero.
        if (submitted === 0) throw new Error(t('offers.bulk.submit_failed'))
        // Some moved: the bar reports those, and this says how many did not,
        // each refusal being the offer's own (no price, not a draft).
        if (failed > 0)
          toastManager.add({
            type: 'error',
            title: t('offers.bulk.not_submitted', { count: failed }),
          })

        return { count: submitted }
      },
      successMessage: t('offers.bulk.submitted'),
      errorMessage: t('offers.bulk.submit_failed'),
    }

    return [submitAction]
  }, [t])

  return (
    <div className="flex flex-col gap-4">
      <PageHeader title={t('offers.title')} subtitle={t('offers.description')} sticky={false} />

      <ResourceTable<Variant>
        hideHeader
        tableKey="seller-offers"
        queryKey="seller-offers"
        queryFn={(params) => sellerClient().variants.list(params)}
        searchParams={search}
        bulkActions={bulkActions}
        actions={() => (
          <Button onClick={() => setPickerOpen(true)}>
            <PlusIcon className="size-4" />
            {t('offers.add')}
          </Button>
        )}
      />

      {/* Listing an offer starts by finding the product, so the picker is the
          entry point rather than a blank form. */}
      <ResourcePickerSheet<MasterProduct>
        open={pickerOpen}
        onOpenChange={setPickerOpen}
        selectedIds={[]}
        queryKey={`seller-${sellerId}-master-products`}
        title={t('offers.picker.title')}
        description={t('offers.picker.description')}
        searchPlaceholder={t('offers.picker.search_placeholder')}
        confirmLabel={t('offers.picker.confirm')}
        search={async (query, page) => {
          const response = await sellerClient().masterProducts.list({
            page,
            ...(query ? { name_cont: query } : {}),
          })
          return { data: response.data, meta: response.meta }
        }}
        getOptionLabel={(product) => product.name}
        getOptionImageUrl={(product) => product.thumbnail_url}
        onConfirmError={(error) =>
          toastManager.add({
            type: 'error',
            title: error instanceof Error ? error.message : t('offers.picker.pick_one'),
          })
        }
        // A new offer is listed against one product. Rejecting keeps the
        // sheet open with the selection, rather than dropping all but one.
        onConfirm={(ids) => {
          if (ids.length > 1) throw new Error(t('offers.picker.pick_one'))
          const productId = ids[0]
          if (!productId) return

          setPickerOpen(false)
          navigate({
            to: '/$sellerId/offers/new',
            params: { sellerId },
            search: { product: productId },
          })
        }}
      />
    </div>
  )
}
