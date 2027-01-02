import { type ResourceSearch, resourceSearchSchema } from '@spree/dashboard-core'
import { createFileRoute } from '@tanstack/react-router'
import { ExchangesPage } from '../../../../pages/exchanges'

export const Route = createFileRoute('/_authenticated/$sellerId/exchanges/')({
  validateSearch: resourceSearchSchema,
  component: ExchangesRoute,
})

function ExchangesRoute() {
  const search = Route.useSearch() as ResourceSearch

  return <ExchangesPage search={search} />
}
