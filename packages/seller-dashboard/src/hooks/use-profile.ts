import { usePermissions } from '@spree/dashboard-core'
import { toastManager } from '@spree/dashboard-ui'
import type { ProfileUpdateParams } from '@spree/seller-sdk'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useParams } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../api-client'
import { ME_KEY } from './use-account'

/** The seller's full record. Fetches only for members who may read the profile. */
export function useProfile({ enabled = true }: { enabled?: boolean } = {}) {
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const { permissions } = usePermissions()

  return useQuery({
    queryKey: ['seller', sellerId, 'profile'],
    queryFn: () => sellerClient().profile.get(),
    enabled: enabled && permissions.can('read', 'seller_profile'),
  })
}

/** Saves part of the seller's own record, wherever in the panel it is edited. */
export function useUpdateProfile() {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const queryClient = useQueryClient()

  return useMutation({
    mutationFn: (params: ProfileUpdateParams) => sellerClient().profile.update(params),
    onSuccess: (updated) => {
      queryClient.setQueryData(['seller', sellerId, 'profile'], updated)
      // The frame reads the name, logos and status from `/me`.
      void queryClient.invalidateQueries({ queryKey: ME_KEY })
      // Onboarding requirements read the profile, so the checklist re-evaluates.
      void queryClient.invalidateQueries({ queryKey: ['seller', sellerId, 'onboarding'] })
      toastManager.add({ type: 'success', title: t('profile.saved') })
    },
    onError: (err) =>
      toastManager.add({
        type: 'error',
        title: err instanceof Error && err.message ? err.message : t('common.error'),
      }),
  })
}
