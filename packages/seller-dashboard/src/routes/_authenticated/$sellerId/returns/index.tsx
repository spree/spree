import { type ResourceSearch, resourceSearchSchema } from '@spree/dashboard-core'
import { createFileRoute } from '@tanstack/react-router'
import { ReturnsPage } from '../../../../pages/returns'

export const Route = createFileRoute('/_authenticated/$sellerId/returns/')({
  validateSearch: resourceSearchSchema,
  component: ReturnsRoute,
})

function ReturnsRoute() {
  const search = Route.useSearch() as ResourceSearch

  return <ReturnsPage search={search} />
}
