// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type SellerInvitationCreateParams = {
  email: string
  /**
   * One of this seller's roles, from `GET /admin/sellers/:seller_id/roles`. Defaults to the Owner
   * role.
   */
  role_id?: string
}
