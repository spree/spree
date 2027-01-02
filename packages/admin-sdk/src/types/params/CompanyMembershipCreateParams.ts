// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type CompanyMembershipCreateParams = {
  /**
   * An existing customer, who becomes a member immediately, even with an unconfirmed email. Only
   * send an account you trust. Send this or `customer_email`.
   */
  customer_id?: string
  /**
   * A customer who has confirmed this email becomes a member immediately; any other email becomes
   * an invitation, and the response is an invitation instead of a membership. Send this or
   * `customer_id`.
   */
  customer_email?: string
  /** One of the company's roles, given to the member or invitation. Buyer when left out. */
  role_id?: string
  metadata?: Record<string, unknown>
}
