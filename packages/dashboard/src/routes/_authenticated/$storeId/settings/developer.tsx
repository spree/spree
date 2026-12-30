import { SettingsGroupPage } from '@spree/dashboard-core'
import { createFileRoute } from '@tanstack/react-router'

export const Route = createFileRoute('/_authenticated/$storeId/settings/developer')({
  component: DeveloperSettingsPage,
})

function DeveloperSettingsPage() {
  const { storeId } = Route.useParams()

  return <SettingsGroupPage tenantId={storeId} group="developer" />
}
