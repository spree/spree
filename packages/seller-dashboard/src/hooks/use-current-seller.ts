import { useQuery } from '@tanstack/react-query'
import { useParams } from '@tanstack/react-router'
import { meQueryOptions } from './use-account'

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

  return useQuery({
    ...meQueryOptions,
    select: (me) => me.sellers.find(({ id }) => id === sellerId),
  })
}
