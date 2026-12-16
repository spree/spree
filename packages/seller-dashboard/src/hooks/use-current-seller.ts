import type { Membership } from '@spree/seller-sdk'
import { useQuery } from '@tanstack/react-query'
import { useParams } from '@tanstack/react-router'
import { sellerClient } from '../api-client'

/**
 * The seller this panel is acting for, as `/me` lists it: its name, status,
 * logo, currencies and timezone.
 *
 * Read from `/me` rather than the profile because every member may read it.
 * The profile also carries tax and billing details, which only members
 * holding `read_seller_profile` may see.
 */
export function useCurrentSeller() {
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })

  const query = useQuery({
    queryKey: ['seller', 'me'],
    queryFn: () => sellerClient().me.get(),
  })

  const seller: Membership | undefined = query.data?.sellers.find(({ id }) => id === sellerId)

  return { ...query, data: seller }
}
