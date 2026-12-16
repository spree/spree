import type { Integration, IntegrationTypeDefinition } from '@spree/admin-sdk'
import { Subject, usePermissions, useResourceKey } from '@spree/dashboard-core'
import {
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
} from '@spree/dashboard-ui'
import { type QueryKey, useQueryClient } from '@tanstack/react-query'
import { type ReactNode, useMemo, useState } from 'react'
import { useIntegrations, useIntegrationTypes } from '../../../hooks/use-integrations'
import { ConfigureIntegrationSheet } from './configure-integration-sheet'
import { IntegrationLogo } from './integration-card'

export interface ConnectableIntegration {
  type: IntegrationTypeDefinition
  /** The store's record for it, active or not; none until it is first connected. */
  integration?: Integration
}

/**
 * Integrations installed on this installation, among those `include` picks,
 * that the store has not switched on yet and the staff member may connect.
 * Declare `include` outside the component so it keeps its identity.
 */
export function useConnectableIntegrations(
  include: (type: IntegrationTypeDefinition) => boolean,
): ConnectableIntegration[] {
  const { permissions } = usePermissions()
  const canCreate = permissions.can('create', Subject.Integration)
  const canUpdate = permissions.can('update', Subject.Integration)
  const { data: types } = useIntegrationTypes()
  const { data: integrations } = useIntegrations()

  return useMemo(() => {
    // Until the store's connections load, an existing one would read as
    // absent and Connect would try to create a second.
    if (!integrations) return []

    const byType = new Map((integrations?.data ?? []).map((record) => [record.type, record]))

    return (types?.data ?? [])
      .filter(include)
      .map((type) => ({ type, integration: byType.get(type.type) }))
      .filter(({ integration }) => (integration ? !integration.active && canUpdate : canCreate))
  }, [types, integrations, include, canCreate, canUpdate])
}

/**
 * Opens the connect sheet for an integration in place. `invalidate` lists
 * the queries that change once it is connected, besides the integrations
 * themselves. `onConnected` runs only when the sheet saved, never on Cancel.
 */
export function useConnectIntegration({
  onConnected,
  invalidate = [],
}: {
  onConnected?: (type: string) => void
  invalidate?: QueryKey[]
} = {}) {
  const queryClient = useQueryClient()
  const integrationsKey = useResourceKey('integrations')
  const [connecting, setConnecting] = useState<ConnectableIntegration | null>(null)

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
        for (const queryKey of [integrationsKey, ...invalidate]) {
          queryClient.invalidateQueries({ queryKey })
        }
      }}
    />
  ) : null

  return { connect: setConnecting, sheet }
}

/** A row promoting one integration: its logo, a pitch, and one action. */
export function IntegrationPromoItem({
  name,
  logoUrl,
  title,
  description,
  action,
}: {
  name: string
  logoUrl: string | null
  title: string
  description: string
  action: ReactNode
}) {
  return (
    <Item variant="outline">
      <ItemMedia>
        <IntegrationLogo name={name} logoUrl={logoUrl} />
      </ItemMedia>
      <ItemContent>
        <ItemTitle>{title}</ItemTitle>
        <ItemDescription>{description}</ItemDescription>
      </ItemContent>
      <ItemActions>{action}</ItemActions>
    </Item>
  )
}
