import { adminClient, useResourceKey } from '@spree/dashboard-core'
import { useQuery } from '@tanstack/react-query'

/** One open cart in full, for its page. A completed cart answers 404. */
export function useCart(cartId: string) {
  return useQuery({
    queryKey: useResourceKey('carts', cartId),
    queryFn: () => adminClient.carts.get(cartId, { expand: ['customer', 'channel'] }),
  })
}
