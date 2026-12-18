import { Subject, usePermissions } from '@spree/dashboard-core'
import type { ProductLinkRender } from '@spree/dashboard-ui'
import { Link, useParams } from '@tanstack/react-router'

/**
 * Links an item list's products to the seller's own product pages, or nothing
 * for a member who may not read products.
 */
export function useProductLink(): ProductLinkRender | undefined {
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const { permissions } = usePermissions()
  if (!permissions.can('read', Subject.Product)) return undefined

  return (productId) => (
    <Link to="/$sellerId/products/$productId" params={{ sellerId, productId }} />
  )
}
