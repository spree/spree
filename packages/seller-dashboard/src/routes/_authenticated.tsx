import { SessionPending, useAuth } from '@spree/dashboard-core'
import { createFileRoute, Navigate, Outlet } from '@tanstack/react-router'

export const Route = createFileRoute('/_authenticated')({
  component: AuthenticatedLayout,
})

function AuthenticatedLayout() {
  const { isInitializing, isAuthenticated, restoreError } = useAuth()
  if (isInitializing || restoreError) return <SessionPending />
  if (!isAuthenticated) return <Navigate to="/login" replace />
  return <Outlet />
}
