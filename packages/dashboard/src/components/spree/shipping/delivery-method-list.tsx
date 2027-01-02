import type { DeliveryMethod } from '@spree/admin-sdk'
import { Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Badge,
  cn,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemTitle,
  insetRowClassName,
  RowActions,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
  useConfirm,
} from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import {
  useDeleteDeliveryMethod,
  useDeliveryRateProviders,
} from '../../../hooks/use-delivery-methods'
import { formatListedPrice, summarizeRules } from '../../../lib/delivery-method-summary'
import { useMethodSheetNavigation } from './use-method-sheet-navigation'

export function DeliveryMethodList({
  methods,
  onAdd,
}: {
  methods: DeliveryMethod[]
  /** Ends the list with a row that adds a method to it. */
  onAdd?: () => void
}) {
  const { t, i18n } = useTranslation()
  const { store, defaultCurrency } = useStore()
  const { openMethod } = useMethodSheetNavigation()
  const confirm = useConfirm()
  const deleteMutation = useDeleteDeliveryMethod()
  const { permissions } = usePermissions()
  const { data: rateProviders } = useDeliveryRateProviders()
  const defaultRateProvider = rateProviders?.default ?? ''

  async function handleDelete(method: DeliveryMethod) {
    const ok = await confirm({
      title: t('admin.delivery_methods.delete_confirm.title'),
      message: t('admin.delivery_methods.delete_confirm.message', { name: method.name }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(method.id).catch(() => undefined)
  }

  return (
    <ul className="divide-inset">
      {methods.length === 0 && (
        <li className="px-5 py-3 text-muted-foreground">
          {t('admin.delivery_profiles.detail.no_methods')}
        </li>
      )}
      {methods.map((method) => {
        const rateProvider = (rateProviders?.data ?? []).find(
          (provider) => provider.type === method.rate_provider,
        )
        // A carrier quotes each shipment live, so this column answers what the
        // price IS rather than naming the provider — which the method is
        // usually named after anyway. Everything else is priced up front: an
        // amount, or free when there is none.
        //
        // A method carrying a rate provider absent from the registry (an
        // uninstalled gem, a disconnected integration) is still not
        // calculator-priced, and calling it free would be a lie about money.
        const carrierPriced = rateProvider
          ? rateProvider.uses_calculator === false
          : !!method.rate_provider && method.rate_provider !== defaultRateProvider
        const price = carrierPriced
          ? t('admin.delivery_methods.carrier_rates')
          : formatListedPrice(
              method.calculator?.preferences,
              defaultCurrency,
              i18n.language,
              t('admin.delivery_methods.free'),
              t('admin.delivery_methods.rule_summary.separator'),
            )

        const ruleSummary = summarizeRules(method.rules, {
          t,
          currency: defaultCurrency,
          weightUnit: store?.weight_unit ?? 'lb',
          locale: i18n.language,
        })

        return (
          <li key={method.id}>
            <Item
              className={cn(
                insetRowClassName,
                'relative flex-nowrap gap-3 border-0 has-[[data-method-open]:hover]:bg-muted/50',
              )}
            >
              <ItemContent className="min-w-0 gap-0.5">
                <ItemTitle className="font-normal">
                  {/* Stretched over the row, so the whole of it opens the method. */}
                  <button
                    type="button"
                    data-method-open
                    className="cursor-pointer text-left outline-none after:absolute after:inset-0 focus-visible:after:ring-2 focus-visible:after:ring-ring/50"
                    onClick={() => openMethod(method.id)}
                  >
                    {method.name}
                  </button>
                </ItemTitle>
                {ruleSummary && (
                  <ItemDescription className="line-clamp-1 text-xs">{ruleSummary}</ItemDescription>
                )}
              </ItemContent>
              {/* Above the stretched button, so the tooltip and menu get their own events. */}
              <ItemActions className="relative z-10 shrink-0">
                {/* On a marketplace this one list holds the operator's methods and
                    every seller's, so a row that is not the operator's says whose
                    it is (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13). */}
                {method.seller_name && <Badge variant="outline">{method.seller_name}</Badge>}
                {method.available_to_sellers && (
                  <Badge variant="secondary">
                    {t('admin.delivery_methods.shared_with_sellers_badge')}
                  </Badge>
                )}
                {!method.storefront_visible && (
                  <Badge variant="outline">
                    {t('admin.delivery_profiles.detail.hidden_badge')}
                  </Badge>
                )}
                {carrierPriced ? (
                  <Tooltip>
                    <TooltipTrigger
                      render={<span className="shrink-0 cursor-default text-base">{price}</span>}
                    />
                    <TooltipContent className="max-w-xs">
                      {t('admin.delivery_methods.carrier_rates_hint', {
                        name: rateProvider?.name ?? method.name,
                      })}
                    </TooltipContent>
                  </Tooltip>
                ) : (
                  <span className="shrink-0 text-base tabular-nums">{price}</span>
                )}
                <RowActions
                  actions={[
                    {
                      key: 'edit',
                      onSelect: () => openMethod(method.id),
                    },
                    {
                      key: 'delete',
                      destructive: true,
                      visible: permissions.can('destroy', Subject.DeliveryMethod),
                      disabled: deleteMutation.isPending,
                      onSelect: () => handleDelete(method),
                    },
                  ]}
                />
              </ItemActions>
            </Item>
          </li>
        )
      })}
      {onAdd && permissions.can('create', Subject.DeliveryMethod) && (
        <li>
          <button
            type="button"
            onClick={onAdd}
            className={cn(
              insetRowClassName,
              'flex cursor-pointer items-center gap-2 text-left text-base text-muted-foreground outline-none transition-colors hover:bg-muted/50 hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring/50',
            )}
          >
            <PlusIcon className="size-4" />
            {t('admin.delivery_profiles.detail.add_method')}
          </button>
        </li>
      )}
    </ul>
  )
}
