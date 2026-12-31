import {
  pendingExportTenant,
  Slot,
  STORE_SELECTION_SLOT,
  type StoreSelectionSlotContext,
  useAuth,
} from '@spree/dashboard-core'
import { createFileRoute, Navigate } from '@tanstack/react-router'
import { useEffect, useState } from 'react'
import { AuthShell } from '../../components/spree/auth-shell'
import { NoStoreAccess } from '../../components/spree/no-store-access'
import { forgetAuthorization, pendingAuthorization } from '../../lib/pending-authorization'
import { authorizeSearchSchema } from '../../schemas/oauth-authorize'

export const Route = createFileRoute('/_authenticated/')({
  component: StoreSelection,
})

function StoreSelection() {
  const { user, logout } = useAuth()
  const [pending] = useState(pendingAuthorization)
  const [exportStoreId] = useState(pendingExportTenant)
  useEffect(forgetAuthorization, [])
  if (!user) return null

  const request = authorizeSearchSchema.safeParse(pending?.search)
  if (pending && request.success) {
    return pending.storeId ? (
      <Navigate
        to="/$storeId/oauth/authorize"
        params={{ storeId: pending.storeId }}
        search={request.data}
        replace
      />
    ) : (
      <Navigate to="/connect" search={request.data} replace />
    )
  }

  if (exportStoreId && user.stores.some((store) => store.id === exportStoreId)) {
    return <Navigate to="/$storeId" params={{ storeId: exportStoreId }} replace />
  }

  const context = { user, signOut: logout }
  return (
    <Slot<StoreSelectionSlotContext>
      name={STORE_SELECTION_SLOT}
      context={context}
      fallback={<FirstStoreRedirect {...context} />}
    />
  )
}

function FirstStoreRedirect(context: StoreSelectionSlotContext) {
  const firstStoreId = context.user.stores[0]?.id
  if (firstStoreId) {
    return <Navigate to="/$storeId" params={{ storeId: firstStoreId }} replace />
  }

  return (
    <AuthShell>
      <NoStoreAccess {...context} />
    </AuthShell>
  )
}
