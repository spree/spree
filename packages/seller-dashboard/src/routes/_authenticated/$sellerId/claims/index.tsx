import { type ResourceSearch, resourceSearchSchema } from '@spree/dashboard-core'
import { createFileRoute } from '@tanstack/react-router'
import { ClaimsPage } from '../../../../pages/claims'

export const Route = createFileRoute('/_authenticated/$sellerId/claims/')({
  validateSearch: resourceSearchSchema,
  component: ClaimsRoute,
})

function ClaimsRoute() {
  const search = Route.useSearch() as ResourceSearch

  return <ClaimsPage search={search} />
}
