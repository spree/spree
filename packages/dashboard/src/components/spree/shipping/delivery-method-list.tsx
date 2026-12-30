import type { DeliveryMethod } from '@spree/admin-sdk'
import { Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Badge,
  CardContent,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  RowActions,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
  useConfirm,
} from '@spree/dashboard-ui'
import { TruckIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import {
  useDeleteDeliveryMethod,
  useDeliveryRateProviders,
} from '../../../hooks/use-delivery-methods'
import { formatListedPrice, summarizeRules } from '../../../lib/delivery-method-summary'
import { useMethodSheetNavigation } from './use-method-sheet-navigation'

export function DeliveryMethodList({
  methods,
  icon: Icon = TruckIcon,
}: {
  methods: DeliveryMethod[]
  icon?: typeof TruckIcon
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

  if (methods.length === 0) {
    return (
      <CardContent>
        <p className="text-muted-foreground text-base">
          {t('admin.delivery_profiles.detail.no_methods')}
        </p>
      </CardContent>
    )
  }

  return (
    <ul className="divide-y divide-border-subtle">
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
            <Item className="relative flex-nowrap gap-3 rounded-none border-0 px-3.5 py-3 has-[[data-method-open]:hover]:bg-muted/50">
              <ItemMedia variant="icon">
                <Icon className="text-muted-foreground" />
              </ItemMedia>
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
                      render={
                        <span className="shrink-0 cursor-default text-base underline decoration-dotted underline-offset-2">
                          {price}
                        </span>
                      }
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
    </ul>
  )
}
