import type { Integration, IntegrationTypeDefinition } from '@spree/admin-sdk'
import { Subject, usePermissions, useResourceKey } from '@spree/dashboard-core'
import {
  Button,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
} from '@spree/dashboard-ui'
import { useQueryClient } from '@tanstack/react-query'
import { Link, useParams } from '@tanstack/react-router'
import { useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useIntegrations, useIntegrationTypes } from '../../../hooks/use-integrations'
import { useTaxProviders } from '../../../hooks/use-tax-rates'
import { ConfigureIntegrationSheet } from '../integrations/configure-integration-sheet'
import { IntegrationLogo } from '../integrations/integration-card'
import { INTERNAL_PROVIDER, useMarketTaxProviders } from './market-tax-providers'

export interface TaxIntegration {
  type: IntegrationTypeDefinition
  /** The store's record for it, active or not; none until it is first connected. */
  integration?: Integration
}

/**
 * Tax services installed on this installation (Avalara AvaTax by default)
 * that the store has not switched on yet and the staff member may connect.
 * An integration's `type` is the same shorthand as its tax engine's id.
 */
export function useConnectableTaxIntegrations(): TaxIntegration[] {
  const { permissions } = usePermissions()
  const canCreate = permissions.can('create', Subject.Integration)
  const canUpdate = permissions.can('update', Subject.Integration)
  const { data: types } = useIntegrationTypes()
  const { data: integrations } = useIntegrations()

  return useMemo(() => {
    const byType = new Map((integrations?.data ?? []).map((record) => [record.type, record]))

    return (types?.data ?? [])
      .filter((type) => type.group === 'tax')
      .map((type) => ({ type, integration: byType.get(type.type) }))
      .filter(({ integration }) => (integration ? !integration.active && canUpdate : canCreate))
  }, [types, integrations, canCreate, canUpdate])
}

/**
 * Opens the connect sheet for a tax service in place, and refreshes the tax
 * engines once it closes so a freshly connected one becomes selectable.
 * `onConnected` runs only when the sheet saved, never on Cancel.
 */
export function useConnectTaxIntegration(onConnected?: (type: string) => void) {
  const queryClient = useQueryClient()
  const taxProvidersKey = useResourceKey('tax-providers')
  const integrationsKey = useResourceKey('integrations')
  const [connecting, setConnecting] = useState<TaxIntegration | null>(null)

  const sheet = connecting ? (
    <ConfigureIntegrationSheet
      key={connecting.type.type}
      type={connecting.type}
      integration={connecting.integration}
      defaultActive
      open
      onSaved={() => onConnected?.(connecting.type.type)}
      onOpenChange={(open) => {
        if (open) return
        setConnecting(null)
        queryClient.invalidateQueries({ queryKey: taxProvidersKey })
        queryClient.invalidateQueries({ queryKey: integrationsKey })
      }}
    />
  ) : null

  return { connect: setConnecting, sheet }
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
        <Item key={type.type} variant="outline">
          <ItemMedia>
            <IntegrationLogo name={type.name} logoUrl={type.logo_url} />
          </ItemMedia>
          <ItemContent>
            <ItemTitle>{t('admin.taxes.integration_promo.title', { name: type.name })}</ItemTitle>
            <ItemDescription>
              {type.description ?? t('admin.taxes.integration_promo.description')}
            </ItemDescription>
          </ItemContent>
          <ItemActions>
            <Button size="sm" onClick={() => connect({ type, integration })}>
              {t('admin.integrations.connect_cta')}
            </Button>
          </ItemActions>
        </Item>
      ))}
      {unused.map((provider) => {
        const type = types?.data.find((candidate) => candidate.type === provider.id)
        return (
          <Item key={provider.id} variant="outline">
            <ItemMedia>
              <IntegrationLogo name={provider.name} logoUrl={type?.logo_url ?? null} />
            </ItemMedia>
            <ItemContent>
              <ItemTitle>
                {t('admin.taxes.integration_promo.unused_title', { name: provider.name })}
              </ItemTitle>
              <ItemDescription>
                {t('admin.taxes.integration_promo.unused_description')}
              </ItemDescription>
            </ItemContent>
            <ItemActions>
              <Button variant="outline" size="sm" asChild>
                <Link to="/$storeId/settings/markets" params={{ storeId }}>
                  {t('admin.taxes.manage_markets')}
                </Link>
              </Button>
            </ItemActions>
          </Item>
        )
      })}
      {sheet}
    </>
  )
}
