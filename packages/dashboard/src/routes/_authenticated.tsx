import { useAuth } from '@spree/dashboard-core'
import { createFileRoute, Navigate, Outlet, useRouter } from '@tanstack/react-router'
import { useEffect, useState } from 'react'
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
  const router = useRouter()
  // Read once, without subscribing: `Navigate` redirects again on every
  // render, so following the address here would never settle.
  const [location] = useState(() => router.state.location)

  useEffect(() => {
    rememberAuthorization(location.pathname, location.search)
  }, [location])

  return <Navigate to="/login" replace />
}
