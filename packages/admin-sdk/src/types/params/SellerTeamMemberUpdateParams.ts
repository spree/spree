// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type SellerTeamMemberUpdateParams = {
  /**
   * The member's roles on this seller, replacing the ones they hold. Ids from
   * `GET /admin/sellers/:seller_id/roles`.
   */
  role_ids: string[]
}
