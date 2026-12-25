import { useResourceMutation } from '@spree/dashboard-core'
import type { AccountUpdateParams, MeResponse } from '@spree/seller-sdk'
import { queryOptions, useQuery, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../api-client'

/**
 * The signed-in person's own account and the sellers they hold a role on.
 *
 * Keyed without the seller, unlike almost everything else in this panel: the
 * account is the same record whichever seller they are acting for, so scoping
 * it per seller would refetch it on every switch and cache the same answer
 * several times over.
 */
export const ME_KEY = ['seller', 'me'] as const

export const meQueryOptions = queryOptions({
  queryKey: ME_KEY,
  queryFn: () => sellerClient().me.get(),
})

/**
 * The signed-in person's own account.
 *
 * @param enabled Defer the request until it is needed. The dialog is mounted
 *   on every page of the panel but only fetches once it opens.
 */
export function useAccount(enabled = true) {
  return useQuery({ ...meQueryOptions, enabled })
}

export function useUpdateAccount() {
  const { t } = useTranslation()
  const queryClient = useQueryClient()

  return useResourceMutation<MeResponse, Error, AccountUpdateParams>({
    mutationFn: (params) => sellerClient().me.update(params),
    // The person is also a row on the team page, so their own name and photo
    // there go stale on a self-edit unless that list is refetched. The hook
    // injects the seller at position 1, which is what the team page keys on.
    invalidate: [['seller', 'team']],
    successMessage: false, // the dialog toasts success itself
    // Field-level 422s never toast — the dialog shows them inline — so this
    // covers everything else: a refusal, a server error, a lost connection.
    errorMessage: t('account.save_failed'),
    // Write the response into the cache rather than leaning on invalidation
    // alone: the query is disabled while the dialog is closed, and an
    // invalidated query with no enabled observer goes stale without
    // refetching — so reopening would render the pre-save account, flashing
    // back a photo that was just removed.
    onSuccess: (updated) => queryClient.setQueryData(ME_KEY, updated),
  })
}
