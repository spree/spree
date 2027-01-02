import { rememberPendingExport, useAuth } from '@spree/dashboard-core'
import { createFileRoute, Navigate, Outlet, useRouter } from '@tanstack/react-router'
import { useEffect, useState } from 'react'
import { forgetAuthorization, rememberAuthorization } from '../lib/pending-authorization'

export const Route = createFileRoute('/_authenticated')({
  component: AuthenticatedLayout,
})

function AuthenticatedLayout() {
  const { isInitializing, isAuthenticated } = useAuth()
  if (isInitializing) return null
  if (!isAuthenticated) return <SignInRedirect />
  return <SignedIn />
}

function SignedIn() {
  const router = useRouter()

  // Signing in arrives on the landing page, which resumes a kept request.
  // Arriving anywhere else, as an accepted invitation does, gives it up.
  useEffect(() => {
    if (router.state.location.pathname !== '/') forgetAuthorization()
  }, [router])

  return <Outlet />
}

function SignInRedirect() {
  const router = useRouter()
  // Read once, without subscribing: `Navigate` redirects again on every
  // render, so following the address here would never settle.
  const [location] = useState(() => router.state.location)

  useEffect(() => {
    rememberAuthorization(location.pathname, location.search)
    rememberPendingExport(location.pathname, location.search)
  }, [location])

  return <Navigate to="/login" replace />
}
