import { useAuth } from '@spree/dashboard-core'
import { createFileRoute, Navigate, Outlet, useRouterState } from '@tanstack/react-router'
import { useEffect } from 'react'
import { rememberAuthorization } from '../lib/pending-authorization'

export const Route = createFileRoute('/_authenticated')({
  component: AuthenticatedLayout,
})

function AuthenticatedLayout() {
  const { isInitializing, isAuthenticated } = useAuth()
  if (isInitializing) return null
  if (!isAuthenticated) return <SignInRedirect />
  return <Outlet />
}

function SignInRedirect() {
  const location = useRouterState({ select: (state) => state.location })

  useEffect(() => {
    rememberAuthorization(location.pathname, location.search)
  }, [location.pathname, location.search])

  return <Navigate to="/login" replace />
}
