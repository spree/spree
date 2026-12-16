// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type SellerRoleUpdateParams = {
  name?: string
  description?: string | null
  /** Permission keys from `GET /admin/permissions?audience=seller`. */
  permissions?: string[]
  /**
   * Owner role only: hold every permission sellers may hold, including ones added later. When true,
   * `permissions` is ignored.
   */
  all_permissions?: boolean
}
