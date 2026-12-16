import type {
  PaginatedResponse,
  SellerRole,
  SellerRoleCreateParams,
  SellerRoleUpdateParams,
  SellerTeamMember,
  SellerTeamMemberUpdateParams,
} from '@spree/admin-sdk'
import { adminClient, useResourceKey, useResourceMutation } from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'

/** The roles the marketplace defines for its sellers' teams, the Owner role first. */
export function useSellerRoles() {
  return useQuery({
    queryKey: useResourceKey('seller-roles'),
    queryFn: () => adminClient.sellerRoles.list(),
  })
}

export function useSellerRole(id: string) {
  const queryClient = useQueryClient()
  const listKey = useResourceKey('seller-roles')
  return useQuery({
    queryKey: [...listKey, id],
    queryFn: () => adminClient.sellerRoles.get(id),
    enabled: id !== '',
    // The list on the same page already holds the role, so editing opens at once.
    initialData: () =>
      queryClient
        .getQueryData<PaginatedResponse<SellerRole>>(listKey)
        ?.data.find((role) => role.id === id),
  })
}

export function useCreateSellerRole() {
  return useResourceMutation<unknown, Error, SellerRoleCreateParams>({
    mutationFn: (params) => adminClient.sellerRoles.create(params),
    invalidate: [['seller-roles']],
    successMessage: false,
    errorMessage: false,
  })
}

export function useUpdateSellerRole() {
  return useResourceMutation<unknown, Error, { id: string; params: SellerRoleUpdateParams }>({
    mutationFn: ({ id, params }) => adminClient.sellerRoles.update(id, params),
    invalidate: [['seller-roles']],
    successMessage: false,
    errorMessage: false,
  })
}

export function useDeleteSellerRole() {
  return useResourceMutation<unknown, Error, string>({
    mutationFn: (id) => adminClient.sellerRoles.delete(id),
    invalidate: [['seller-roles']],
    successMessage: false,
    errorMessage: false,
  })
}

/** Sellers not linked to a role yet, with what linking would give each. */
export function useUnlinkedSellers(id: string) {
  return useQuery({
    queryKey: [...useResourceKey('seller-roles'), id, 'unlinked-sellers'],
    queryFn: () => adminClient.sellerRoles.unlinkedSellers.list(id),
    enabled: id !== '',
  })
}

export function useLinkSellers() {
  return useResourceMutation<unknown, Error, string>({
    mutationFn: (id) => adminClient.sellerRoles.linkSellers(id),
    invalidate: [['seller-roles']],
    successMessage: i18n.t('admin.seller_roles.messages.sellers_linked'),
  })
}

/** One seller's roles: what its team members can be given. */
export function useSellerMemberRoles(sellerId: string) {
  return useQuery({
    queryKey: useResourceKey('sellers', sellerId, 'roles'),
    queryFn: () => adminClient.sellers.roles.list(sellerId),
  })
}

export function useUpdateSellerTeamMember(sellerId: string) {
  return useResourceMutation<
    SellerTeamMember,
    Error,
    { id: string; params: SellerTeamMemberUpdateParams }
  >({
    mutationFn: ({ id, params }) => adminClient.sellers.team.update(sellerId, id, params),
    invalidate: [
      ['sellers', sellerId, 'team'],
      ['sellers', sellerId, 'invitations'],
    ],
    successMessage: i18n.t('admin.sellers.team.messages.role_changed'),
  })
}
