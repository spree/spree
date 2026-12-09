import type { IntegrationTypeDefinition } from '@spree/admin-sdk'
import { useResourceKey } from '@spree/dashboard-core'
import { Button } from '@spree/dashboard-ui'
import { Link, useParams } from '@tanstack/react-router'
import { useMemo } from 'react'
import { useTranslation } from 'react-i18next'
import { useIntegrationTypes } from '../../../hooks/use-integrations'
import { useTaxProviders } from '../../../hooks/use-tax-rates'
import {
  type ConnectableIntegration,
  IntegrationPromoItem,
  useConnectableIntegrations,
  useConnectIntegration,
} from '../integrations/integration-promo'
import { INTERNAL_PROVIDER, useMarketTaxProviders } from './market-tax-providers'

const isTaxType = (type: IntegrationTypeDefinition) => type.group === 'tax'

/**
 * Tax services installed on this installation (Avalara AvaTax by default)
 * that the store has not switched on yet and the staff member may connect.
 * An integration's `type` is the same shorthand as its tax engine's id.
 */
export function useConnectableTaxIntegrations(): ConnectableIntegration[] {
  return useConnectableIntegrations(isTaxType)
}

/**
 * Opens the connect sheet for a tax service in place, and refreshes the tax
 * engines once it closes so a freshly connected one becomes selectable.
 * `onConnected` runs only when the sheet saved, never on Cancel.
 */
export function useConnectTaxIntegration(onConnected?: (type: string) => void) {
  return useConnectIntegration({ onConnected, invalidate: [useResourceKey('tax-providers')] })
}

/**
 * Promotes the installed tax services on the Taxes page: one not connected
 * yet is offered for connecting, and one connected but used by no market
 * points at the markets. Stays out of the way of a store whose markets all
 * calculate tax through a service already.
 */
export function TaxIntegrationPromo() {
  const { t } = useTranslation()
  const { storeId } = useParams({ strict: false }) as { storeId: string }
  const connectable = useConnectableTaxIntegrations()
  const { connect, sheet } = useConnectTaxIntegration()
  const { groups } = useMarketTaxProviders()
  const { data: providers } = useTaxProviders()
  const { data: types } = useIntegrationTypes()

  const someMarketOnRates =
    groups.length === 0 || groups.some((group) => group.providerId === INTERNAL_PROVIDER)

  // Connected and selectable, but no market calculates tax through it yet.
  const unused = useMemo(() => {
    if (groups.length === 0) return []

    const usedIds = new Set(groups.map((group) => group.providerId))
    const taxTypes = new Map(
      (types?.data ?? []).filter((type) => type.group === 'tax').map((type) => [type.type, type]),
    )
    return (providers?.data ?? []).filter(
      (provider) =>
        provider.id !== INTERNAL_PROVIDER &&
        provider.available &&
        !usedIds.has(provider.id) &&
        taxTypes.has(provider.id),
    )
  }, [groups, providers, types])

  if (!someMarketOnRates) return null
  if (connectable.length === 0 && unused.length === 0) return null

  return (
    <>
      {connectable.map(({ type, integration }) => (
        <IntegrationPromoItem
          key={type.type}
          name={type.name}
          logoUrl={type.logo_url}
          title={t('admin.taxes.integration_promo.title', { name: type.name })}
          description={type.description ?? t('admin.taxes.integration_promo.description')}
          action={
            <Button size="sm" onClick={() => connect({ type, integration })}>
              {t('admin.integrations.connect_cta')}
            </Button>
          }
        />
      ))}
      {unused.map((provider) => {
        const type = types?.data.find((candidate) => candidate.type === provider.id)
        return (
          <IntegrationPromoItem
            key={provider.id}
            name={provider.name}
            logoUrl={type?.logo_url ?? null}
            title={t('admin.taxes.integration_promo.unused_title', { name: provider.name })}
            description={t('admin.taxes.integration_promo.unused_description')}
            action={
              <Button variant="outline" size="sm" asChild>
                <Link to="/$storeId/settings/markets" params={{ storeId }}>
                  {t('admin.taxes.manage_markets')}
                </Link>
              </Button>
            }
          />
        )
      })}
      {sheet}
    </>
  )
}
