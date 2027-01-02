import type {
  AuthProvidersResponse,
  CodeInput,
  CountryCode,
  CurrencyCode,
  ListParams,
  PaginatedResponse,
  PreferenceSchema,
  RequestFn,
  RequestOptions,
  UploadFileOptions,
} from '@spree/sdk-core'
import { transformListParams, uploadFile } from '@spree/sdk-core'
import type {
  Account,
  AuthTokens,
  Balance,
  BulkProductResult,
  Claim,
  Country,
  DashboardCounter,
  Delivery,
  DeliveryMethod,
  DeliveryProfile,
  DeliveryZone,
  DigitalAsset,
  Exchange,
  Export,
  FileUpload,
  Fulfillment,
  Import,
  ImportFilters,
  ImportRow,
  ImportRowFilters,
  ImportRowSort,
  ImportSort,
  Invitation,
  InvitationAcceptanceLink,
  Invoice,
  InvoiceRequest,
  Market,
  OptionType,
  OptionValue,
  Order,
  OrderDocument,
  PackageType,
  Payout,
  PayoutAccountLink,
  Policy,
  Product,
  ProductType,
  Profile,
  Reason,
  ReportingResult,
  RequirementStatus,
  RequirementSubmission,
  Return,
  SellerSummary,
  ShippingLabel,
  StockLocation,
  Store,
  TaxIdentifier,
  TeamMember,
  Transfer,
} from './types'
import type {
  ClaimFilters,
  ClaimSort,
  DeliveryMethodFilters,
  DeliveryMethodSort,
  DeliveryProfileFilters,
  DeliveryProfileSort,
  DigitalAssetFilters,
  DigitalAssetSort,
  ExchangeFilters,
  ExchangeSort,
  InvoiceFilters,
  InvoiceSort,
  OptionTypeFilters,
  OptionTypeSort,
  OrderDocumentFilters,
  OrderDocumentSort,
  OrderFilters,
  OrderSort,
  PackageTypeFilters,
  PackageTypeSort,
  PolicyFilters,
  PolicySort,
  ProductFilters,
  ProductSort,
  ProductTypeFilters,
  ProductTypeSort,
  ReturnFilters,
  ReturnSort,
  SellerPayoutFilters,
  SellerPayoutSort,
  SellerTransferFilters,
  SellerTransferSort,
  StockLocationFilters,
  StockLocationSort,
} from './types/filters.generated'
import type {
  AccountUpdateParams,
  ClaimCancelParams,
  ClaimCreateParams,
  ClaimDenyParams,
  ClaimResolveParams,
  DeliveryCreateParams,
  DeliveryMethodCreateParams,
  DeliveryMethodUpdateParams,
  DeliveryUpdateParams,
  DigitalAssetCreateParams,
  DigitalAssetUpdateParams,
  ExchangeCancelParams,
  ExchangeCreateParams,
  ExchangeFulfillParams,
  ExchangeReceiveParams,
  FileUploadCreateParams,
  FulfillmentFulfillParams,
  FulfillmentSplitParams,
  FulfillmentUpdateParams,
  ImportCompleteMappingParams,
  ImportCreateParams,
  InvitationAcceptParams,
  InvoiceCreateParams,
  LoginParams,
  OnboardingPayoutAccountParams,
  OptionTypeCreateParams,
  OptionValueCreateParams,
  OrderAddressCorrectionParams,
  OrderCancelParams,
  OrderDocumentCreateParams,
  OrderDocumentUpdateParams,
  OrderNotesParams,
  PackageTypeCreateParams,
  PackageTypeUpdateParams,
  PasswordResetCreateParams,
  PasswordResetUpdateParams,
  PolicyCreateParams,
  PolicyUpdateParams,
  ProductBulkDestroyParams,
  ProductBulkStatusParams,
  ProductBulkSubmitParams,
  ProductCreateParams,
  ProductUpdateParams,
  ProductVariantParams,
  ProfileUpdateParams,
  RequirementSubmissionParams,
  ReturnCancelParams,
  ReturnCreateParams,
  ReturnReceiveParams,
  ReturnRefundParams,
  SellerExportCreateParams,
  SellerTaxIdentifierCreateParams,
  SellerTaxIdentifierUpdateParams,
  ShippingLabelCreateParams,
  StockLocationCreateParams,
  StockLocationUpdateParams,
  TeamMemberCreateParams,
} from './types/params'

export type * from './types/params'

/** @deprecated Renamed to `ProductVariantParams`. */
export type SellerProductVariantParams = ProductVariantParams

// `pnpm docs:examples` writes the `@example` and `@see` tags on the methods
// below from examples/ and the API reference. Edit those, not the tags.
/**
 * Resource methods for the Spree Seller API — the marketplace seller panel.
 *
 * Every path is relative to `/api/v3/seller` and is scoped server-side to the
 * seller named in `X-Spree-Seller-Id`, so nothing here takes a seller id: a
 * seller acts as one seller at a time, chosen from the list `me()` returns.
 */
export class SellerClient {
  constructor(private readonly request: RequestFn) {}

  readonly auth = {
    /**
     * Signs a seller in. Fails for a store staff member who runs no seller —
     * authenticating is not enough, since staff share the same user class.
     *
     * @example
     * ```ts
     * const auth = await client.auth.login({
     *   email: 'seller@example.com',
     *   password: 'password123',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/login | API reference}
     */
    login: (params: LoginParams, options?: RequestOptions): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', '/auth/login', { ...options, body: params }),

    /**
     * Exchanges the refresh cookie for a fresh access token.
     *
     * @example
     * ```ts
     * const auth = await client.auth.refresh()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/refresh-token | API reference}
     */
    refresh: (options?: RequestOptions): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', '/auth/refresh', options),

    /**
     * Clears the session server-side and drops the refresh cookie.
     *
     * @example
     * ```ts
     * await client.auth.logout()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/logout | API reference}
     */
    logout: (options?: RequestOptions): Promise<void> =>
      this.request<void>('POST', '/auth/logout', options),

    /**
     * Sign-in methods this marketplace offers sellers, for the login page.
     *
     * @example
     * ```ts
     * const { providers } = await client.auth.providers()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/list-authentication-providers | API reference}
     */
    providers: (options?: RequestOptions): Promise<AuthProvidersResponse> =>
      this.request<AuthProvidersResponse>('GET', '/auth/providers', options),

    /**
     * Reads an invitation from the emailed link, before anyone signs in — the
     * page needs the invited address to decide whether it is asking someone to
     * set a password or to confirm the one they already have.
     *
     * @example
     * ```ts
     * const invitation = await client.auth.lookupInvitation('inv_xxx', 'token-from-email')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/look-up-an-invitation | API reference}
     */
    lookupInvitation: (
      invitationId: string,
      token: string,
      options?: RequestOptions,
    ): Promise<Invitation> =>
      this.request<Invitation>('GET', `/auth/invitations/${invitationId}/lookup`, {
        ...options,
        params: { token },
      }),

    /**
     * Accepts the invitation and returns a signed-in seller session, so the
     * new member lands in the panel rather than on a login form.
     *
     * @example
     * ```ts
     * const auth = await client.auth.acceptInvitation('inv_xxx', 'token-from-email', {
     *   password: 'password123',
     *   password_confirmation: 'password123',
     *   first_name: 'Jane',
     *   last_name: 'Doe',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/accept-an-invitation | API reference}
     */
    acceptInvitation: (
      invitationId: string,
      token: string,
      params: InvitationAcceptParams,
      options?: RequestOptions,
    ): Promise<AuthTokens> =>
      this.request<AuthTokens>('POST', `/auth/invitations/${invitationId}/accept`, {
        ...options,
        params: { token },
        body: params,
      }),

    /**
     * Asks for a password reset email. Always resolves (202) whether or not the
     * address matches a seller, so this cannot be used to discover which
     * accounts exist. The emailed link opens the seller panel — `redirect_url`
     * when it passes the store's allowed-origin check, otherwise the panel
     * origin the server resolves for itself.
     *
     * @example
     * ```ts
     * await client.auth.requestPasswordReset({
     *   email: 'seller@example.com',
     *   redirect_url: 'https://sellers.your-store.com/reset-password',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/request-password-reset | API reference}
     */
    requestPasswordReset: (
      params: PasswordResetCreateParams,
      options?: RequestOptions,
    ): Promise<void> =>
      this.request<void>('POST', '/auth/password_resets', { ...options, body: params }),

    /**
     * Spends a reset token: sets the new password and returns a signed-in
     * seller session, so they land in the panel rather than on a login form.
     * The token is single-use, and resetting revokes every other session the
     * account holds.
     *
     * @example
     * ```ts
     * const auth = await client.auth.resetPassword('reset-token-from-email', {
     *   password: 'new-password-123',
     *   password_confirmation: 'new-password-123',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/authentication/reset-password | API reference}
     */
    resetPassword: (
      token: string,
      params: PasswordResetUpdateParams,
      options?: RequestOptions,
    ): Promise<AuthTokens> =>
      this.request<AuthTokens>('PATCH', `/auth/password_resets/${encodeURIComponent(token)}`, {
        ...options,
        body: params,
      }),
  }

  /**
   * The signed-in person: who they are, which sellers they may act for, and
   * what they may do on the selected one.
   *
   * `permission_keys` is empty until a seller is named — capability is per
   * seller, so there is no answer spanning all of them.
   *
   * Read it with `me.get()` and edit it with `me.update()`. Calling `me()`
   * directly still works for code written against 1.0.0-beta.1/beta.2, but is
   * deprecated and warns once per client.
   */
  readonly me: MeResource = Object.assign(
    (options?: RequestOptions): Promise<MeResponse> => {
      if (!this.meCallDeprecationWarned) {
        this.meCallDeprecationWarned = true
        console.warn(
          '[@spree/seller-sdk] `client.me()` is deprecated; use `client.me.get()` instead.',
        )
      }
      return this.me.get(options)
    },
    {
      get: (options?: RequestOptions): Promise<MeResponse> =>
        this.request<MeResponse>('GET', '/me', options),

      update: (params: AccountUpdateParams, options?: RequestOptions): Promise<MeResponse> =>
        this.request<MeResponse>('PATCH', '/me', { ...options, body: params }),
    },
  )

  private meCallDeprecationWarned = false

  /** The seller's own record, as they maintain it. */
  readonly profile = {
    /**
     * @example
     * ```ts
     * const profile = await client.profile.get()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/profile/get-profile | API reference}
     */
    get: (options?: RequestOptions): Promise<Profile> =>
      this.request<Profile>('GET', '/profile', options),

    /**
     * Edits presentation, contact details and addresses. `status`, the
     * settlement terms and `slug` are readable but not writable — the
     * lifecycle belongs to the marketplace operator.
     *
     * @example
     * ```ts
     * const profile = await client.profile.update({
     *   name: 'Acme Outfitters',
     *   contact_email: 'hello@acme.example',
     *   legal_name: 'Acme Outfitters Ltd',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/profile/update-profile | API reference}
     */
    update: (params: ProfileUpdateParams, options?: RequestOptions): Promise<Profile> =>
      this.request<Profile>('PATCH', '/profile', { ...options, body: params }),
  }

  /**
   * The seller's own tax registrations — the numbers the marketplace's
   * commission invoice is made out to. A collection, like a company's: a
   * business trading in several regimes holds a registration in each.
   */
  readonly taxIdentifiers = {
    /**
     * @example
     * ```ts
     * const { data: taxIdentifiers } = await client.taxIdentifiers.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/tax-identifiers/list-tax-registrations | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: TaxIdentifier[] }> =>
      this.request<{ data: TaxIdentifier[] }>('GET', '/tax_identifiers', options),

    /**
     * @example
     * ```ts
     * const taxIdentifier = await client.taxIdentifiers.create({
     *   kind: 'eu_vat',
     *   value: 'DE123456788',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/tax-identifiers/add-a-tax-registration | API reference}
     */
    create: (
      params: SellerTaxIdentifierCreateParams,
      options?: RequestOptions,
    ): Promise<TaxIdentifier> =>
      this.request<TaxIdentifier>('POST', '/tax_identifiers', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const taxIdentifier = await client.taxIdentifiers.update('txi_xxx', {
     *   value: 'DE987654321',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/tax-identifiers/correct-a-tax-registration | API reference}
     */
    update: (
      id: string,
      params: SellerTaxIdentifierUpdateParams,
      options?: RequestOptions,
    ): Promise<TaxIdentifier> =>
      this.request<TaxIdentifier>('PATCH', `/tax_identifiers/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.taxIdentifiers.delete('txi_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/tax-identifiers/remove-a-tax-registration | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/tax_identifiers/${id}`, options),

    /**
     * Asks the registry whether the number is still registered. A verdict
     * answers "valid now", so a number verified last year may have lapsed.
     *
     * @example
     * ```ts
     * const taxIdentifier = await client.taxIdentifiers.validate('txi_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/tax-identifiers/re-check-a-registration-against-its-registry | API reference}
     */
    validate: (id: string, options?: RequestOptions): Promise<TaxIdentifier> =>
      this.request<TaxIdentifier>('POST', `/tax_identifiers/${id}/validate`, options),
  }

  /** Who runs this seller. */
  readonly team = {
    /**
     * @example
     * ```ts
     * const { data: members } = await client.team.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/team/list-team-members | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: TeamMember[] }> =>
      this.request<{ data: TeamMember[] }>('GET', '/team', options),

    /**
     * Invites a colleague. They join when they accept; the seller's own
     * lifecycle is untouched, since hiring is not a transition.
     *
     * @example
     * ```ts
     * const invitation = await client.team.invite({
     *   email: 'colleague@example.com',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/team/invite-a-team-member | API reference}
     */
    invite: (params: TeamMemberCreateParams, options?: RequestOptions): Promise<Invitation> =>
      this.request<Invitation>('POST', '/team', { ...options, body: params }),

    /**
     * Revokes a member's access. The last remaining member cannot be removed.
     *
     * @example
     * ```ts
     * await client.team.delete('adm_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/team/remove-a-team-member | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/team/${id}`, options),
  }

  /**
   * Countries for the panel's address forms — public reference data, the same
   * list the storefront serves.
   */
  readonly countries = {
    /**
     * @example
     * ```ts
     * const { data: countries } = await client.countries.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/countries/list-countries | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: SellerCountry[] }> =>
      this.request<{ data: SellerCountry[] }>('GET', '/countries', options),
  }

  /**
   * What the marketplace asks of this seller before it will admit them.
   *
   * Singular: the checklist is always the acting seller's. Every answer is
   * computed server-side by the one evaluator the operator's view also uses,
   * so the panel and the operator cannot show different progress.
   */
  readonly onboarding = {
    /**
     * @example
     * ```ts
     * const onboarding = await client.onboarding.get()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/onboarding/get-onboarding-checklist | API reference}
     */
    get: (options?: RequestOptions): Promise<OnboardingResponse> =>
      this.request<OnboardingResponse>('GET', '/onboarding', options),

    /**
     * Says the seller is ready. Refused with the blocking requirements named
     * when something required is still outstanding.
     *
     * @example
     * ```ts
     * const onboarding = await client.onboarding.submitForReview()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/onboarding/submit-for-review | API reference}
     */
    submitForReview: (options?: RequestOptions): Promise<OnboardingResponse> =>
      this.request<OnboardingResponse>('POST', '/onboarding/submit_for_review', options),

    /**
     * A fresh link to wherever the marketplace's payout provider collects
     * what it needs before it will pay this seller.
     *
     * Asked for at the moment the seller acts, never rendered with the
     * checklist: these links are short-lived and single-use, so one made
     * while drawing a page is often dead before it is clicked. Answers
     * `{ url: null }` when the provider hosts no onboarding — a marketplace
     * paying by hand collects those details itself.
     *
     * @example
     * ```ts
     * const link = await client.onboarding.payoutAccount({
     *   refresh_url: 'https://sellers.your-store.com/onboarding',
     *   return_url: 'https://sellers.your-store.com/onboarding',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/onboarding/get-a-payout-account-link | API reference}
     */
    payoutAccount: (
      data: OnboardingPayoutAccountParams,
      options?: RequestOptions,
    ): Promise<PayoutAccountLink> =>
      this.request<PayoutAccountLink>('POST', '/onboarding/payout_account', {
        ...options,
        body: data,
      }),
  }

  /**
   * What the seller submits about one requirement: an attestation they tick,
   * a document they upload, a reference they paste.
   *
   * Create only — a submission records what was said and when, so the seller
   * submits again rather than editing, and the latest one counts.
   */
  readonly requirementSubmissions = {
    /**
     * @example
     * ```ts
     * const submission = await client.requirementSubmissions.create('selreq_xxx', {
     *   note: 'Confirmed.',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/onboarding/submit-against-a-requirement | API reference}
     */
    create: (
      requirementId: string,
      params: RequirementSubmissionParams,
      options?: RequestOptions,
    ): Promise<RequirementSubmission> =>
      this.request<RequirementSubmission>('POST', `/requirements/${requirementId}/submissions`, {
        ...options,
        body: params,
      }),
  }

  /**
   * Offers nobody has accepted yet.
   *
   * Sending one lives on `team` — that is hiring — while chasing or
   * withdrawing one is bookkeeping on the offer itself.
   */
  readonly invitations = {
    /**
     * Pending only; an accepted invitation is a team member.
     *
     * @example
     * ```ts
     * const { data: invitations } = await client.invitations.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/team/list-pending-invitations | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: Invitation[] }> =>
      this.request<{ data: Invitation[] }>('GET', '/invitations', options),

    /**
     * Sends the email again, for a colleague who never got the first one.
     *
     * @example
     * ```ts
     * const invitation = await client.invitations.resend('inv_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/team/resend-an-invitation | API reference}
     */
    resend: (id: string, options?: RequestOptions): Promise<Invitation> =>
      this.request<Invitation>('PATCH', `/invitations/${id}/resend`, options),

    /**
     * Withdraws an offer that has not been accepted.
     *
     * @example
     * ```ts
     * await client.invitations.delete('inv_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/team/revoke-an-invitation | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/invitations/${id}`, options),

    /**
     * The link a colleague opens to join; it carries the invitation's token.
     *
     * @example
     * ```ts
     * const link = await client.invitations.acceptanceLink('inv_xxx')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/team/get-an-invitation-acceptance-link | API reference}
     */
    acceptanceLink: (id: string, options?: RequestOptions): Promise<InvitationAcceptanceLink> =>
      this.request<InvitationAcceptanceLink>('GET', `/invitations/${id}/acceptance_link`, options),
  }

  /**
   * The seller's own catalog — products they own outright. Every call is
   * rooted in the seller server-side, so an id belonging to another seller
   * is a 404. Variants listed against shared master-catalog products are a
   * separate surface.
   */
  readonly products = {
    /**
     * @example
     * ```ts
     * const { data: products, meta } = await client.products.list({
     *   status_eq: 'draft',
     *   sort: '-created_at',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/list-products | API reference}
     */
    list: (
      params?: ListParams<ProductFilters, ProductSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Product>> =>
      this.request<PaginatedResponse<Product>>('GET', '/products', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @param expand associations to include — the product form asks for
     *   nested variant prices and stock levels (e.g.
     *   `variants.prices,variants.stock_levels`) alongside
     *   `variants,media,default_variant,submission`.
     * @example
     * ```ts
     * const product = await client.products.get('prod_UkLWZg9DAJ', 'variants,media')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/get-a-product | API reference}
     */
    get: (id: string, expand?: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('GET', `/products/${id}`, {
        ...options,
        params: expand ? { expand } : undefined,
      }),

    /**
     * @example
     * ```ts
     * const product = await client.products.create({
     *   name: 'Hand-thrown mug',
     *   description: '<p>Stoneware, glazed by hand.</p>',
     *   prices: [{ currency: 'USD', amount: '24.00' }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/create-a-product | API reference}
     */
    create: (params: ProductCreateParams, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('POST', '/products', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const product = await client.products.update('prod_UkLWZg9DAJ', {
     *   name: 'Hand-thrown mug, large',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/update-a-product | API reference}
     */
    update: (id: string, params: ProductUpdateParams, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.products.delete('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/delete-a-product | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/products/${id}`, options),

    /**
     * Ask the marketplace to put this product on sale.
     *
     * Status is not an attribute a seller can send: whether a listing goes
     * live is the operator's decision, so it moves through these actions.
     *
     * @example
     * ```ts
     * const product = await client.products.submit('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/submit-a-product-for-review | API reference}
     */
    submit: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/submit`, options),

    /**
     * Take a listing back down. Withdrawing your own needs nobody's approval.
     *
     * @example
     * ```ts
     * const product = await client.products.draft('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/move-a-product-back-to-draft | API reference}
     */
    draft: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/draft`, options),

    /**
     * @example
     * ```ts
     * const product = await client.products.archive('prod_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/archive-a-product | API reference}
     */
    archive: (id: string, options?: RequestOptions): Promise<Product> =>
      this.request<Product>('PATCH', `/products/${id}/archive`, options),

    /**
     * Submit a selection for review.
     *
     * Only a draft or a rejected listing can be submitted, so a mixed
     * selection moves what it can: `product_count` is what was submitted and
     * `skipped_count` — present only when something was skipped — is what was
     * already on sale, already in review, or archived.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkSubmit({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/submit-products-for-review | API reference}
     */
    bulkSubmit: (
      params: ProductBulkSubmitParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_submit', { ...options, body: params }),

    /**
     * Move a selection to `draft` or `archived`.
     *
     * There is no bulk route onto `active`: a listing goes on sale when the
     * marketplace approves it, one at a time.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkStatusUpdate({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     *   status: 'archived',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/change-the-status-of-products | API reference}
     */
    bulkStatusUpdate: (
      params: ProductBulkStatusParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('POST', '/products/bulk_status_update', { ...options, body: params }),

    /**
     * Delete a selection. Ids outside this seller's catalog are ignored.
     *
     * @example
     * ```ts
     * const result = await client.products.bulkDestroy({
     *   ids: ['prod_UkLWZg9DAJ', 'prod_9XbR2kQwLm'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/delete-products | API reference}
     */
    bulkDestroy: (
      params: ProductBulkDestroyParams,
      options?: RequestOptions,
    ): Promise<BulkProductResult> =>
      this.request('DELETE', '/products/bulk_destroy', { ...options, body: params }),

    /**
     * The downloadable files on one of this seller's products. Upload a file
     * with `files.upload(file, { visibility: 'private' })` first and send its
     * `signed_id`.
     */
    digitalAssets: {
      /**
       * @example
       * ```ts
       * const { data: digitalAssets } = await client.products.digitalAssets.list('prod_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/list-product-digital-assets | API reference}
       */
      list: (
        productId: string,
        params?: ListParams<DigitalAssetFilters, DigitalAssetSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<DigitalAsset>> =>
        this.request<PaginatedResponse<DigitalAsset>>(
          'GET',
          `/products/${productId}/digital_assets`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),

      /**
       * @example
       * ```ts
       * const digitalAsset = await client.products.digitalAssets.get('prod_UkLWZg9DAJ', 'dig_k5nR8xLqPz')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/get-a-product-digital-asset | API reference}
       */
      get: (productId: string, id: string, options?: RequestOptions): Promise<DigitalAsset> =>
        this.request<DigitalAsset>('GET', `/products/${productId}/digital_assets/${id}`, options),

      /**
       * @example
       * ```ts
       * // `signed_id` comes from `files.upload()` with `visibility: 'private'`.
       * const digitalAsset = await client.products.digitalAssets.create('prod_UkLWZg9DAJ', {
       *   signed_id: 'eyJfcmFpbHMiOnsiZGF0YSI6MTIzfX0=--abc123',
       *   authorized_clicks: 5,
       *   authorized_days: 30,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/create-a-product-digital-asset | API reference}
       */
      create: (
        productId: string,
        params: DigitalAssetCreateParams,
        options?: RequestOptions,
      ): Promise<DigitalAsset> =>
        this.request<DigitalAsset>('POST', `/products/${productId}/digital_assets`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * // `null` falls back to the marketplace's download settings.
       * const digitalAsset = await client.products.digitalAssets.update(
       *   'prod_UkLWZg9DAJ',
       *   'dig_k5nR8xLqPz',
       *   { authorized_clicks: 10, authorized_days: null },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/update-a-product-digital-asset | API reference}
       */
      update: (
        productId: string,
        id: string,
        params: DigitalAssetUpdateParams,
        options?: RequestOptions,
      ): Promise<DigitalAsset> =>
        this.request<DigitalAsset>('PATCH', `/products/${productId}/digital_assets/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.products.digitalAssets.delete('prod_UkLWZg9DAJ', 'dig_k5nR8xLqPz')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/delete-a-product-digital-asset | API reference}
       */
      delete: (productId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/products/${productId}/digital_assets/${id}`, options),
    },

    /**
     * The product's gallery. Files are added and updated through the
     * product's own `media`; removing one is its own call.
     */
    media: {
      /**
       * @example
       * ```ts
       * await client.products.media.delete('prod_UkLWZg9DAJ', 'media_k5nR8xLqPz')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/products/delete-a-product-media-file | API reference}
       */
      delete: (productId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/products/${productId}/media/${id}`, options),
    },
  }

  /**
   * What this seller has sold. A basket spanning several sellers is split
   * into one order each, so these are the seller's own orders rather than a
   * filtered view of somebody else's.
   */
  readonly orders = {
    /**
     * @example
     * ```ts
     * const { data: orders, meta } = await client.orders.list({
     *   fulfillment_status_eq: 'unfulfilled',
     *   sort: '-completed_at',
     *   limit: 25,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/orders/list-orders | API reference}
     */
    list: (
      params?: ListParams<OrderFilters, OrderSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Order>> =>
      this.request<PaginatedResponse<Order>>('GET', '/orders', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * One of this seller's orders.
     *
     * Takes `(id, params, options)` like every other expandable `get` in the
     * Spree SDKs, so the second argument is the query rather than request
     * options — pass `undefined` for it when only options are wanted.
     *
     * @param params `expand: ['payment_splits']` adds this order's share of
     *   the payment the buyer made for the whole basket. A basket placed with
     *   one seller only does not split and has no shares.
     * @example
     * ```ts
     * const order = await client.orders.get('or_UkLWZg9DAJ', { expand: ['payment_splits'] })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/orders/get-an-order | API reference}
     */
    get: (id: string, params?: { expand?: string[] }, options?: RequestOptions): Promise<Order> =>
      this.request<Order>('GET', `/orders/${id}`, {
        ...options,
        params: params?.expand?.length ? { expand: params.expand.join(',') } : undefined,
      }),

    /**
     * Withdraws from an order this seller cannot fulfil.
     *
     * `refund_payments` hands back what the buyer paid for these goods — a
     * seller is merchant of record for their own child order, and on a split
     * checkout only that order's share is settled. There is no
     * `refund_amount`: withdrawing from the whole order returns what that
     * order was paid, and a partial figure is a return.
     *
     * @example
     * ```ts
     * const order = await client.orders.cancel('or_UkLWZg9DAJ', {
     *   cancel_reason_id: 'ocr_UkLWZg9DAJ',
     *   cancel_note: 'Out of stock with the supplier',
     *   refund_payments: true,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/orders/cancel-an-order | API reference}
     */
    cancel: (id: string, params?: OrderCancelParams, options?: RequestOptions): Promise<Order> =>
      this.request<Order>('PATCH', `/orders/${id}/cancel`, { ...options, body: params }),

    /**
     * Corrects where the goods go or who the invoice names.
     *
     * Send only the lines that change: the rest of the address is carried
     * over. Nothing else about the order is writable here.
     *
     * @example
     * ```ts
     * const order = await client.orders.address('or_UkLWZg9DAJ', {
     *   shipping_address: { address1: '9 Corrected Way', city: 'Portland', postal_code: '97201' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/orders/correct-an-order-address | API reference}
     */
    address: (
      id: string,
      params: OrderAddressCorrectionParams,
      options?: RequestOptions,
    ): Promise<Order> =>
      this.request<Order>('PATCH', `/orders/${id}/address`, { ...options, body: params }),

    /**
     * The notes on an order: the instructions the buyer left, and the
     * seller's own working note.
     *
     * A marketplace basket splits into one order per seller, so the internal
     * note here is the seller's alone.
     */
    notes: {
      /**
       * @example
       * ```ts
       * const order = await client.orders.notes.get('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/orders/get-order-notes | API reference}
       */
      get: (orderId: string, options?: RequestOptions): Promise<Order> =>
        this.request<Order>('GET', `/orders/${orderId}/notes`, options),

      /**
       * Send only the note that changes: an absent key leaves the other
       * alone, while an empty string clears it. `internal_note` takes HTML
       * and is sanitized on save — `internal_note_html` reads it back.
       *
       * @example
       * ```ts
       * const order = await client.orders.notes.update('or_UkLWZg9DAJ', {
       *   internal_note: '<p>Packed with the fragile insert.</p>',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/orders/update-order-notes | API reference}
       */
      update: (
        orderId: string,
        params: OrderNotesParams,
        options?: RequestOptions,
      ): Promise<Order> =>
        this.request<Order>('PATCH', `/orders/${orderId}/notes`, { ...options, body: params }),
    },

    /** The parcels owed on one order. */
    fulfillments: {
      /**
       * @example
       * ```ts
       * const { data: fulfillments } = await client.orders.fulfillments.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/list-fulfillments | API reference}
       */
      list: (orderId: string, options?: RequestOptions): Promise<{ data: Fulfillment[] }> =>
        this.request<{ data: Fulfillment[] }>('GET', `/orders/${orderId}/fulfillments`, options),

      /**
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.get('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/show-a-fulfillment | API reference}
       */
      get: (orderId: string, id: string, options?: RequestOptions): Promise<Fulfillment> =>
        this.request<Fulfillment>('GET', `/orders/${orderId}/fulfillments/${id}`, options),

      /**
       * Ships the parcel. `items` narrows it to part of what the fulfillment
       * holds, which splits the rest onto a new one.
       *
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.fulfill('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ', {
       *   tracking: '1Z879E930346834440',
       *   tracking_carrier: 'ups',
       *   notify_customer: true,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/fulfill-ship-a-parcel | API reference}
       */
      fulfill: (
        orderId: string,
        id: string,
        params?: FulfillmentFulfillParams,
        options?: RequestOptions,
      ): Promise<Fulfillment> =>
        this.request<Fulfillment>('PATCH', `/orders/${orderId}/fulfillments/${id}/fulfill`, {
          ...options,
          body: params,
        }),

      /**
       * The tracking pair, where the parcel ships from, and which quoted
       * service carries it.
       *
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.update('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ', {
       *   tracking: '1Z879E930346834440',
       *   tracking_carrier: 'ups',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/update-tracking | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: FulfillmentUpdateParams,
        options?: RequestOptions,
      ): Promise<Fulfillment> =>
        this.request<Fulfillment>('PATCH', `/orders/${orderId}/fulfillments/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * A parcel this seller is not going to send after all.
       *
       * @example
       * ```ts
       * const fulfillment = await client.orders.fulfillments.cancel('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/cancel-a-parcel | API reference}
       */
      cancel: (orderId: string, id: string, options?: RequestOptions): Promise<Fulfillment> =>
        this.request<Fulfillment>('PATCH', `/orders/${orderId}/fulfillments/${id}/cancel`, options),

      /**
       * Moves part of what this parcel holds onto one of its own, for goods
       * leaving separately. Answers with every fulfillment on the order, since
       * splitting rewrites more than one.
       *
       * @example
       * ```ts
       * const { data: fulfillments } = await client.orders.fulfillments.split(
       *   'or_UkLWZg9DAJ',
       *   'ful_UkLWZg9DAJ',
       *   {
       *     variant_id: 'variant_86Rf07xd4z',
       *     quantity: 1,
       *   },
       * )
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/split-a-parcel | API reference}
       */
      split: (
        orderId: string,
        id: string,
        params: FulfillmentSplitParams,
        options?: RequestOptions,
      ): Promise<{ data: Fulfillment[] }> =>
        this.request<{ data: Fulfillment[] }>(
          'PATCH',
          `/orders/${orderId}/fulfillments/${id}/split`,
          { ...options, body: params },
        ),

      /**
       * The tracked consignments of one of the seller's parcels. A seller
       * ships on manual methods, so tracking numbers are entered here by hand.
       */
      deliveries: {
        /**
         * @example
         * ```ts
         * const { data: deliveries } = await client.orders.fulfillments.deliveries.list(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/list-deliveries | API reference}
         */
        list: (
          orderId: string,
          fulfillmentId: string,
          options?: RequestOptions,
        ): Promise<{ data: Delivery[] }> =>
          this.request<{ data: Delivery[] }>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries`,
            options,
          ),

        /**
         * @example
         * ```ts
         * const delivery = await client.orders.fulfillments.deliveries.get(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'dlv_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/show-a-delivery | API reference}
         */
        get: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<Delivery> =>
          this.request<Delivery>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries/${id}`,
            options,
          ),

        /**
         * @example
         * ```ts
         * const delivery = await client.orders.fulfillments.deliveries.create(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   {
         *     tracking_number: '1Z879E930346834440',
         *     carrier: 'ups',
         *   },
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/add-a-delivery | API reference}
         */
        create: (
          orderId: string,
          fulfillmentId: string,
          params: DeliveryCreateParams,
          options?: RequestOptions,
        ): Promise<Delivery> =>
          this.request<Delivery>(
            'POST',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries`,
            { ...options, body: params },
          ),

        /**
         * @example
         * ```ts
         * const delivery = await client.orders.fulfillments.deliveries.update(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'dlv_UkLWZg9DAJ',
         *   { tracking_number: '1Z879E930346834441' },
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/correct-a-delivery | API reference}
         */
        update: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          params: DeliveryUpdateParams,
          options?: RequestOptions,
        ): Promise<Delivery> =>
          this.request<Delivery>(
            'PATCH',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries/${id}`,
            { ...options, body: params },
          ),

        /**
         * @example
         * ```ts
         * await client.orders.fulfillments.deliveries.delete(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'dlv_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/delete-a-delivery | API reference}
         */
        delete: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<void> =>
          this.request<void>(
            'DELETE',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/deliveries/${id}`,
            options,
          ),
      },

      /**
       * Labels on the seller's own parcels. Sellers upload postage they bought
       * elsewhere and print it back; buying and refunding need the operator's
       * carrier account, so neither is offered here.
       *
       * Upload the file with `files.upload()` and pass the returned
       * `signed_id` as `file_signed_id`.
       */
      labels: {
        /**
         * @example
         * ```ts
         * const { data: labels } = await client.orders.fulfillments.labels.list(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/list-shipping-labels | API reference}
         */
        list: (
          orderId: string,
          fulfillmentId: string,
          options?: RequestOptions,
        ): Promise<{ data: ShippingLabel[] }> =>
          this.request<{ data: ShippingLabel[] }>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels`,
            options,
          ),

        /**
         * @example
         * ```ts
         * const label = await client.orders.fulfillments.labels.get(
         *   'or_UkLWZg9DAJ',
         *   'ful_UkLWZg9DAJ',
         *   'lbl_UkLWZg9DAJ',
         * )
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/show-a-shipping-label | API reference}
         */
        get: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>(
            'GET',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels/${id}`,
            options,
          ),

        /**
         * @example
         * ```ts
         * const label = await client.orders.fulfillments.labels.create('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ', {
         *   file_signed_id: 'signed_id_from_files_upload',
         *   tracking_number: '1Z879E930346834440',
         *   cost: '6.50',
         *   currency: 'USD',
         * })
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/upload-a-shipping-label | API reference}
         */
        create: (
          orderId: string,
          fulfillmentId: string,
          params: ShippingLabelCreateParams,
          options?: RequestOptions,
        ): Promise<ShippingLabel> =>
          this.request<ShippingLabel>(
            'POST',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels`,
            { ...options, body: params },
          ),

        /**
         * @example
         * ```ts
         * await client.orders.fulfillments.labels.delete('or_UkLWZg9DAJ', 'ful_UkLWZg9DAJ', 'lbl_UkLWZg9DAJ')
         * ```
         * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/delete-an-uploaded-label | API reference}
         */
        delete: (
          orderId: string,
          fulfillmentId: string,
          id: string,
          options?: RequestOptions,
        ): Promise<void> =>
          this.request<void>(
            'DELETE',
            `/orders/${orderId}/fulfillments/${fulfillmentId}/labels/${id}`,
            options,
          ),
      },
    },

    /**
     * The order's invoices, issued in the seller's name. `create` records one
     * from the seller's own invoicing software: upload the PDF with
     * `files.upload()` (`visibility: 'private'`) and send its `signed_id`.
     */
    invoices: {
      list: (
        orderId: string,
        params?: ListParams<InvoiceFilters, InvoiceSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<Invoice>> =>
        this.request<PaginatedResponse<Invoice>>('GET', `/orders/${orderId}/invoices`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/invoices/upload-an-invoice | API reference}
       */
      create: (
        orderId: string,
        params: InvoiceCreateParams,
        options?: RequestOptions,
      ): Promise<Invoice> =>
        this.request<Invoice>('POST', `/orders/${orderId}/invoices`, { ...options, body: params }),
    },

    /** The buyer's requests for an invoice on this order. */
    invoiceRequests: {
      /**
       * @example
       * ```ts
       * const { data: invoiceRequests } = await client.orders.invoiceRequests.list('or_UkLWZg9DAJ', {
       *   status_eq: 'open',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/invoices/list-an-orders-invoice-requests | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<{ status_eq?: 'open' | 'fulfilled' }>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<InvoiceRequest>> =>
        this.request<PaginatedResponse<InvoiceRequest>>(
          'GET',
          `/orders/${orderId}/invoice_requests`,
          {
            ...options,
            params: params ? transformListParams(params) : undefined,
          },
        ),
    },

    /** Other paperwork on the order, private unless `customer_visible` is set. */
    documents: {
      /**
       * @example
       * ```ts
       * const { data: documents } = await client.orders.documents.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/order-documents/list-an-orders-documents | API reference}
       */
      list: (
        orderId: string,
        params?: ListParams<OrderDocumentFilters, OrderDocumentSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<OrderDocument>> =>
        this.request<PaginatedResponse<OrderDocument>>('GET', `/orders/${orderId}/documents`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),

      /**
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/order-documents/upload-an-order-document | API reference}
       */
      create: (
        orderId: string,
        params: OrderDocumentCreateParams,
        options?: RequestOptions,
      ): Promise<OrderDocument> =>
        this.request<OrderDocument>('POST', `/orders/${orderId}/documents`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const document = await client.orders.documents.update('or_UkLWZg9DAJ', 'odoc_UkLWZg9DAJ', {
       *   customer_visible: true,
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/order-documents/update-an-order-document | API reference}
       */
      update: (
        orderId: string,
        id: string,
        params: OrderDocumentUpdateParams,
        options?: RequestOptions,
      ): Promise<OrderDocument> =>
        this.request<OrderDocument>('PATCH', `/orders/${orderId}/documents/${id}`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * await client.orders.documents.delete('or_UkLWZg9DAJ', 'odoc_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/order-documents/delete-an-order-document | API reference}
       */
      delete: (orderId: string, id: string, options?: RequestOptions): Promise<void> =>
        this.request<void>('DELETE', `/orders/${orderId}/documents/${id}`, options),
    },

    /**
     * Goods coming back. The seller is merchant of record for their own
     * child order, so approving, receiving and refunding are all theirs.
     */
    returns: {
      /**
       * @example
       * ```ts
       * const { data: returns } = await client.orders.returns.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/list-order-returns | API reference}
       */
      list: (orderId: string, options?: RequestOptions): Promise<{ data: Return[] }> =>
        this.request<{ data: Return[] }>('GET', `/orders/${orderId}/returns`, {
          ...options,
          // The nested collections are expand-gated server-side, so a bare
          // list answers with the record and none of its contents.
          params: { expand: 'return_line_items,return_line_items.variant,reason' },
        }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.get('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/show-a-return | API reference}
       */
      get: (orderId: string, id: string, options?: RequestOptions): Promise<Return> =>
        this.request<Return>('GET', `/orders/${orderId}/returns/${id}`, {
          ...options,
          params: { expand: 'return_line_items,return_line_items.variant,reason' },
        }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.create('or_UkLWZg9DAJ', {
       *   items: [{ fulfillment_item_id: 'fi_UkLWZg9DAJ', quantity: 1 }],
       *   reason_id: 'rar_UkLWZg9DAJ',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/open-a-return | API reference}
       */
      create: (
        orderId: string,
        params: ReturnCreateParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('POST', `/orders/${orderId}/returns`, { ...options, body: params }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.approve('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/approve-a-return | API reference}
       */
      approve: (orderId: string, id: string, options?: RequestOptions): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/approve`, options),

      /**
       * `items` carries what actually arrived; omit it to receive it all.
       *
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.receive('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
       *   items: [{ return_line_item_id: 'rli_UkLWZg9DAJ', quantity: 1, resellable: true }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/receive-a-return | API reference}
       */
      receive: (
        orderId: string,
        id: string,
        params?: ReturnReceiveParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/receive`, {
          ...options,
          body: params,
        }),

      /**
       * Bounded by the return, and by this order's share of a split payment.
       *
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.refund('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
       *   refund_method: 'original_payment',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/refund-a-return | API reference}
       */
      refund: (
        orderId: string,
        id: string,
        params?: ReturnRefundParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/refund`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const orderReturn = await client.orders.returns.cancel('or_UkLWZg9DAJ', 'ret_UkLWZg9DAJ', {
       *   reason: 'Customer decided to keep the goods',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/cancel-a-return | API reference}
       */
      cancel: (
        orderId: string,
        id: string,
        params?: ReturnCancelParams,
        options?: RequestOptions,
      ): Promise<Return> =>
        this.request<Return>('PATCH', `/orders/${orderId}/returns/${id}/cancel`, {
          ...options,
          body: params,
        }),
    },

    /** Goods swapped for different ones. */
    exchanges: {
      /**
       * @example
       * ```ts
       * const { data: exchanges } = await client.orders.exchanges.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/list-order-exchanges | API reference}
       */
      list: (orderId: string, options?: RequestOptions): Promise<{ data: Exchange[] }> =>
        this.request<{ data: Exchange[] }>('GET', `/orders/${orderId}/exchanges`, {
          ...options,
          // The nested collections are expand-gated server-side, so a bare
          // list answers with the record and none of its contents.
          params: {
            expand:
              'exchange_line_items,exchange_line_items.original_variant,exchange_line_items.new_variant,reason',
          },
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.get('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/show-an-exchange | API reference}
       */
      get: (orderId: string, id: string, options?: RequestOptions): Promise<Exchange> =>
        this.request<Exchange>('GET', `/orders/${orderId}/exchanges/${id}`, {
          ...options,
          params: {
            expand:
              'exchange_line_items,exchange_line_items.original_variant,exchange_line_items.new_variant,reason',
          },
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.create('or_UkLWZg9DAJ', {
       *   items: [
       *     { fulfillment_item_id: 'fi_UkLWZg9DAJ', new_variant_id: 'variant_86Rf07xd4z', quantity: 1 },
       *   ],
       *   reason_id: 'rar_UkLWZg9DAJ',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/open-an-exchange | API reference}
       */
      create: (
        orderId: string,
        params: ExchangeCreateParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('POST', `/orders/${orderId}/exchanges`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.approve('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/approve-an-exchange | API reference}
       */
      approve: (orderId: string, id: string, options?: RequestOptions): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/approve`, options),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.receive('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ', {
       *   items: [{ exchange_line_item_id: 'eli_UkLWZg9DAJ', quantity: 1, resellable: true }],
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/receive-an-exchange | API reference}
       */
      receive: (
        orderId: string,
        id: string,
        params?: ExchangeReceiveParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/receive`, {
          ...options,
          body: params,
        }),

      /**
       * Sends the replacement, settling any price difference.
       *
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.fulfill('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/send-the-replacement | API reference}
       */
      fulfill: (
        orderId: string,
        id: string,
        params?: ExchangeFulfillParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/fulfill`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const exchange = await client.orders.exchanges.cancel('or_UkLWZg9DAJ', 'exch_UkLWZg9DAJ', {
       *   reason: 'Customer kept the original',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/cancel-an-exchange | API reference}
       */
      cancel: (
        orderId: string,
        id: string,
        params?: ExchangeCancelParams,
        options?: RequestOptions,
      ): Promise<Exchange> =>
        this.request<Exchange>('PATCH', `/orders/${orderId}/exchanges/${id}/cancel`, {
          ...options,
          body: params,
        }),
    },

    /**
     * Something went wrong with a delivery, put right without necessarily
     * asking for the goods back.
     */
    claims: {
      /**
       * @example
       * ```ts
       * const { data: claims } = await client.orders.claims.list('or_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/list-order-claims | API reference}
       */
      list: (orderId: string, options?: RequestOptions): Promise<{ data: Claim[] }> =>
        this.request<{ data: Claim[] }>('GET', `/orders/${orderId}/claims`, {
          ...options,
          // The nested collections are expand-gated server-side, so a bare
          // list answers with the record and none of its contents.
          params: { expand: 'claim_line_items,claim_line_items.variant,reason' },
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.get('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/show-a-claim | API reference}
       */
      get: (orderId: string, id: string, options?: RequestOptions): Promise<Claim> =>
        this.request<Claim>('GET', `/orders/${orderId}/claims/${id}`, {
          ...options,
          params: { expand: 'claim_line_items,claim_line_items.variant,reason' },
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.create('or_UkLWZg9DAJ', {
       *   items: [{ line_item_id: 'li_UkLWZg9DAJ', quantity: 1, description: 'Arrived damaged' }],
       *   reason_id: 'clr_UkLWZg9DAJ',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/open-a-claim | API reference}
       */
      create: (
        orderId: string,
        params: ClaimCreateParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('POST', `/orders/${orderId}/claims`, { ...options, body: params }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.approve('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ')
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/approve-a-claim | API reference}
       */
      approve: (orderId: string, id: string, options?: RequestOptions): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/approve`, options),

      /**
       * Money back, a replacement shipment, or both.
       *
       * @example
       * ```ts
       * const claim = await client.orders.claims.resolve('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ', {
       *   resolution: 'refund',
       *   refund_method: 'original_payment',
       *   amount: '19.99',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/resolve-a-claim | API reference}
       */
      resolve: (
        orderId: string,
        id: string,
        params: ClaimResolveParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/resolve`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.deny('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ', {
       *   reason: 'Reported after the claim window closed',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/deny-a-claim | API reference}
       */
      deny: (
        orderId: string,
        id: string,
        params?: ClaimDenyParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/deny`, {
          ...options,
          body: params,
        }),

      /**
       * @example
       * ```ts
       * const claim = await client.orders.claims.cancel('or_UkLWZg9DAJ', 'claim_UkLWZg9DAJ', {
       *   reason: 'Customer found the missing item',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/cancel-a-claim | API reference}
       */
      cancel: (
        orderId: string,
        id: string,
        params?: ClaimCancelParams,
        options?: RequestOptions,
      ): Promise<Claim> =>
        this.request<Claim>('PATCH', `/orders/${orderId}/claims/${id}/cancel`, {
          ...options,
          body: params,
        }),
    },
  }

  /**
   * The marketplace's own vocabularies, and the carrier registry. Read-only:
   * a seller picks from these, the operator decides what is in them.
   */
  readonly returnReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.returnReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/list-return-reasons | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: Reason[] }> =>
      this.request<{ data: Reason[] }>('GET', '/return_reasons', options),
  }

  readonly claimReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.claimReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/list-claim-reasons | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: Reason[] }> =>
      this.request<{ data: Reason[] }>('GET', '/claim_reasons', options),
  }

  readonly orderCancellationReasons = {
    /**
     * @example
     * ```ts
     * const { data: reasons } = await client.orderCancellationReasons.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/orders/list-order-cancellation-reasons | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: Reason[] }> =>
      this.request<{ data: Reason[] }>('GET', '/order_cancellation_reasons', options),
  }

  readonly trackingCarriers = {
    /**
     * @example
     * ```ts
     * const { data: carriers } = await client.trackingCarriers.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/fulfillments/list-tracking-carriers | API reference}
     */
    list: (
      options?: RequestOptions,
    ): Promise<{ data: Array<{ id: string; name: string; country: CountryCode | null }> }> =>
      this.request<{ data: Array<{ id: string; name: string; country: CountryCode | null }> }>(
        'GET',
        '/tracking_carriers',
        options,
      ),
  }

  /**
   * Uploading the files a profile, a requirement submission or an import
   * uses. Each upload returns a `signed_id`: pass it unchanged as the
   * submission's `file_signed_id`, the profile's `logo_signed_id`, and so on,
   * within a day, after which it expires.
   */
  readonly files = {
    /**
     * Creates an upload. JSON metadata returns `upload`, the storage target to
     * send the bytes to; a `FormData` body with a `file` part stores the bytes
     * directly and returns `upload: null`. `upload()` does both steps for you.
     *
     * @example
     * ```ts
     * const file = await client.files.create({
     *   filename: 'registration.pdf',
     *   content_type: 'application/pdf',
     *   byte_size: 51234,
     *   visibility: 'private',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/files/upload-a-file | API reference}
     */
    create: (
      params: FileUploadCreateParams | FormData,
      options?: RequestOptions,
    ): Promise<FileUpload> =>
      this.request<FileUpload>('POST', '/files', { ...options, body: params }),

    /**
     * Uploads a file and resolves to the response, whose `signed_id` the endpoint using the file takes.
     *
     * @example
     * ```ts
     * declare const file: Blob
     *
     * const upload = await client.files.upload(file, { visibility: 'private' })
     * const document = await client.orders.documents.create('or_UkLWZg9DAJ', {
     *   label: 'CMR consignment note',
     *   file_signed_id: upload.signed_id,
     * })
     * ```
     */
    upload: (
      file: Blob,
      options: UploadFileOptions = {},
      requestOptions?: RequestOptions,
    ): Promise<FileUpload> =>
      uploadFile((body) => this.files.create(body, requestOptions), file, options),
  }

  /**
   * CSV of this seller's own records — what they sold, or their catalogue.
   *
   * Created, polled until `done`, then downloaded. There is no list: a seller
   * has no export history page, and no delete: how long a file is kept is the
   * marketplace's business.
   *
   * Scoped server-side to the acting seller, so an export can only ever
   * contain their own rows however the request is filtered.
   */
  readonly exports = {
    /**
     * @example
     * ```ts
     * const exp = await client.exports.create({
     *   type: 'orders',
     *   search_params: { completed_at_gt: '2026-01-01' },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exports/create-an-export | API reference}
     */
    create: (params: SellerExportCreateParams, options?: RequestOptions): Promise<Export> =>
      this.request<Export>('POST', '/exports', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const exp = await client.exports.get('exp_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exports/get-an-export | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Export> =>
      this.request<Export>('GET', `/exports/${id}`, options),
  }

  /**
   * The types a seller may list a product against. Read only — defining a
   * type is the operator's. A seller picks one because it is the template
   * that hands their product its option types and delivery profile.
   */
  readonly productTypes = {
    /**
     * @example
     * ```ts
     * const { data: productTypes } = await client.productTypes.list({
     *   name_cont: 'apparel',
     *   sort: 'name',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/product-types/list-product-types | API reference}
     */
    list: (
      params?: ListParams<ProductTypeFilters, ProductTypeSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<ProductType>> =>
      this.request<PaginatedResponse<ProductType>>('GET', '/product_types', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const productType = await client.productTypes.get('pt_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/product-types/get-a-product-type | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<ProductType> =>
      this.request<ProductType>('GET', `/product_types/${id}`, options),
  }

  /**
   * The marketplace's option types (Size, Colour), which a seller builds
   * their variants from. Pass `expand: ['option_values']` for the values a
   * variant may take. A seller adds a type or a value only when the
   * marketplace allows it (`seller_option_additions` on `me.get()`), and
   * never changes one.
   */
  readonly optionTypes = {
    /**
     * @example
     * ```ts
     * const { data: optionTypes } = await client.optionTypes.list({
     *   expand: ['option_values'],
     *   sort: 'position',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/option-types/list-option-types | API reference}
     */
    list: (
      params?: ListParams<OptionTypeFilters, OptionTypeSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<OptionType>> =>
      this.request<PaginatedResponse<OptionType>>('GET', '/option_types', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const optionType = await client.optionTypes.get('opt_UkLWZg9DAJ', {
     *   expand: ['option_values'],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/option-types/get-an-option-type | API reference}
     */
    get: (
      id: string,
      params?: { expand?: string[] },
      options?: RequestOptions,
    ): Promise<OptionType> =>
      this.request<OptionType>('GET', `/option_types/${id}`, {
        ...options,
        params: params?.expand?.length ? { expand: params.expand.join(',') } : undefined,
      }),

    /**
     * Answers the existing type, unchanged, when its name is taken.
     *
     * @example
     * ```ts
     * const optionType = await client.optionTypes.create({
     *   label: 'Material',
     *   kind: 'dropdown',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/option-types/add-an-option-type | API reference}
     */
    create: (params: OptionTypeCreateParams, options?: RequestOptions): Promise<OptionType> =>
      this.request<OptionType>('POST', '/option_types', { ...options, body: params }),

    optionValues: {
      /**
       * Answers the existing value, unchanged, when its name is taken.
       *
       * @example
       * ```ts
       * const optionValue = await client.optionTypes.optionValues.create('opt_UkLWZg9DAJ', {
       *   label: 'Navy blue',
       *   color_code: '#000080',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/option-types/add-an-option-value | API reference}
       */
      create: (
        optionTypeId: string,
        params: OptionValueCreateParams,
        options?: RequestOptions,
      ): Promise<OptionValue> =>
        this.request<OptionValue>('POST', `/option_types/${optionTypeId}/option_values`, {
          ...options,
          body: params,
        }),
    },
  }

  /**
   * The marketplace's markets, for choosing where a product may be sold. Read
   * only: send the chosen ids as a product's `market_ids`.
   */
  readonly markets = {
    /**
     * @example
     * ```ts
     * const { data: markets } = await client.markets.list()
     * const [market] = markets
     *
     * // Sell everywhere except the first market, when the store has one.
     * if (market) {
     *   await client.products.update('prod_86Rf07xd4z', {
     *     market_availability: 'all_except',
     *     market_ids: [market.id],
     *   })
     * }
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/markets/list-markets | API reference}
     */
    list: (params?: ListParams, options?: RequestOptions): Promise<PaginatedResponse<Market>> =>
      this.request<PaginatedResponse<Market>>('GET', '/markets', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),
  }

  /**
   * The marketplace's delivery profiles — what kind of goods a product is
   * (parcel, digital, pallet). Read only: a seller assigns one to their
   * product and never defines one.
   */
  readonly deliveryProfiles = {
    /**
     * @example
     * ```ts
     * const { data: deliveryProfiles } = await client.deliveryProfiles.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-profiles/list-delivery-profiles | API reference}
     */
    list: (
      params?: ListParams<DeliveryProfileFilters, DeliveryProfileSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DeliveryProfile>> =>
      this.request<PaginatedResponse<DeliveryProfile>>('GET', '/delivery_profiles', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),
  }

  /**
   * The marketplace's delivery zones — where its methods may ship to.
   *
   * Read only, like profiles. Pass `delivery_profile_id` to list only the
   * zones under one profile, which is what the method form's picker asks for.
   */
  readonly deliveryZones = {
    /**
     * @example
     * ```ts
     * const { data: deliveryZones } = await client.deliveryZones.list({
     *   delivery_profile_id: 'fp_UkLWZg9DAJ',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-zones/list-delivery-zones | API reference}
     */
    list: (
      params?: DeliveryZoneListParams,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DeliveryZone>> => {
      // `delivery_profile_id` is sent alongside the Ransack query rather than
      // through it: the endpoint reads it as a plain parameter, and
      // `transformListParams` would wrap it into `q[...]` where the filter is
      // silently ignored — leaving the picker offering every zone in the store.
      const { delivery_profile_id: deliveryProfileId, ...listParams } = params ?? {}

      return this.request<PaginatedResponse<DeliveryZone>>('GET', '/delivery_zones', {
        ...options,
        params: {
          ...transformListParams(listParams),
          ...(deliveryProfileId ? { delivery_profile_id: deliveryProfileId } : {}),
        },
      })
    },
  }

  /**
   * How this seller ships.
   *
   * `list()` carries the seller's own methods alongside the marketplace ones
   * the operator shares with sellers; a shared row comes back with
   * `editable: false` and every write against it is a 404.
   *
   * Neither the rate provider nor the fulfillment provider is settable — a
   * seller prices their own rates and enters tracking numbers by hand,
   * because carrier accounts belong to the marketplace.
   */
  readonly deliveryMethods = {
    /**
     * @example
     * ```ts
     * const { data: deliveryMethods } = await client.deliveryMethods.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-methods/list-delivery-methods | API reference}
     */
    list: (
      params?: ListParams<DeliveryMethodFilters, DeliveryMethodSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<DeliveryMethod>> =>
      this.request<PaginatedResponse<DeliveryMethod>>('GET', '/delivery_methods', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const deliveryMethod = await client.deliveryMethods.get('dm_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-methods/retrieve-a-delivery-method | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<DeliveryMethod> =>
      this.request<DeliveryMethod>('GET', `/delivery_methods/${id}`, options),

    /**
     * @example
     * ```ts
     * const deliveryMethod = await client.deliveryMethods.create({
     *   name: 'Next day',
     *   delivery_profile_id: 'fp_UkLWZg9DAJ',
     *   calculator: { type: 'flat_rate', preferences: { amount: '9.99', currency: 'USD' } },
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-methods/create-a-delivery-method | API reference}
     */
    create: (
      params: DeliveryMethodCreateParams,
      options?: RequestOptions,
    ): Promise<DeliveryMethod> =>
      this.request<DeliveryMethod>('POST', '/delivery_methods', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const deliveryMethod = await client.deliveryMethods.update('dm_UkLWZg9DAJ', {
     *   name: 'Next day (tracked)',
     *   estimated_transit_business_days_min: 1,
     *   estimated_transit_business_days_max: 2,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-methods/update-a-delivery-method | API reference}
     */
    update: (
      id: string,
      params: DeliveryMethodUpdateParams,
      options?: RequestOptions,
    ): Promise<DeliveryMethod> =>
      this.request<DeliveryMethod>('PATCH', `/delivery_methods/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.deliveryMethods.delete('dm_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-methods/retire-a-delivery-method | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/delivery_methods/${id}`, options),

    /**
     * The ways a method can be priced, with each one's preference schema.
     *
     * @example
     * ```ts
     * const { data: calculators } = await client.deliveryMethods.calculators()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-methods/list-the-ways-a-method-can-be-priced | API reference}
     */
    calculators: (options?: RequestOptions): Promise<{ data: DeliveryCalculatorType[] }> =>
      this.request<{ data: DeliveryCalculatorType[] }>(
        'GET',
        '/delivery_methods/calculators',
        options,
      ),

    /**
     * The conditions a seller may put on their own method.
     *
     * @example
     * ```ts
     * const { data: ruleTypes } = await client.deliveryMethods.ruleTypes()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/delivery-methods/list-the-conditions-a-method-can-carry | API reference}
     */
    ruleTypes: (options?: RequestOptions): Promise<{ data: DeliveryMethodRuleType[] }> =>
      this.request<{ data: DeliveryMethodRuleType[] }>(
        'GET',
        '/delivery_methods/rule_types',
        options,
      ),
  }

  /**
   * Where this seller keeps stock, and so where their returns are sent.
   *
   * No delete: a location holds stock levels and is named on historical
   * fulfillments, so a seller retires one by setting `active` to false.
   */
  readonly stockLocations = {
    /**
     * @example
     * ```ts
     * const { data: stockLocations } = await client.stockLocations.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/stock-locations/list-stock-locations | API reference}
     */
    list: (
      params?: ListParams<StockLocationFilters, StockLocationSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<StockLocation>> =>
      this.request<PaginatedResponse<StockLocation>>('GET', '/stock_locations', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const stockLocation = await client.stockLocations.get('sloc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/stock-locations/get-a-stock-location | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<StockLocation> =>
      this.request<StockLocation>('GET', `/stock_locations/${id}`, options),

    /**
     * @example
     * ```ts
     * const stockLocation = await client.stockLocations.create({
     *   name: 'Brooklyn warehouse',
     *   kind: 'warehouse',
     *   country_code: 'US',
     *   state_code: 'NY',
     *   city: 'Brooklyn',
     *   zipcode: '11201',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/stock-locations/create-a-stock-location | API reference}
     */
    create: (params: StockLocationCreateParams, options?: RequestOptions): Promise<StockLocation> =>
      this.request<StockLocation>('POST', '/stock_locations', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const stockLocation = await client.stockLocations.update('sloc_UkLWZg9DAJ', {
     *   returns_enabled: true,
     *   phone: '+1 718 555 0100',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/stock-locations/update-a-stock-location | API reference}
     */
    update: (
      id: string,
      params: StockLocationUpdateParams,
      options?: RequestOptions,
    ): Promise<StockLocation> =>
      this.request<StockLocation>('PATCH', `/stock_locations/${id}`, {
        ...options,
        body: params,
      }),
  }

  /**
   * What this seller packs their goods into: the boxes their parcels ship in,
   * the cartons their products are packed into, the pallets a wholesale order
   * leaves on.
   *
   * The listing carries the marketplace's own packaging alongside the
   * seller's, so a seller can pack into the operator's standard cartons
   * rather than re-measuring them. Those rows report `editable: false` and
   * are refused by every write.
   */
  readonly packageTypes = {
    /**
     * @example
     * ```ts
     * const { data: packageTypes } = await client.packageTypes.list({ owner: 'mine' })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/package-types/list-package-types | API reference}
     */
    list: (
      params?: ListParams<PackageTypeFilters, PackageTypeSort> & { owner?: 'mine' },
      options?: RequestOptions,
    ): Promise<PaginatedResponse<PackageType>> => {
      // `owner` is a plain query param the controller reads directly, so it
      // is lifted out before the Ransack transform, which would otherwise
      // send it as `q[owner]` and the filter would silently do nothing.
      const { owner, ...listParams } = params ?? {}

      return this.request<PaginatedResponse<PackageType>>('GET', '/package_types', {
        ...options,
        params: {
          ...(params ? transformListParams(listParams) : {}),
          ...(owner ? { owner } : {}),
        },
      })
    },

    /**
     * @example
     * ```ts
     * const packageType = await client.packageTypes.get('pkgtype_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/package-types/get-a-package-type | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<PackageType> =>
      this.request<PackageType>('GET', `/package_types/${id}`, options),

    /**
     * @example
     * ```ts
     * const packageType = await client.packageTypes.create({
     *   name: 'Medium box',
     *   kind: 'box',
     *   length: 40,
     *   width: 30,
     *   height: 20,
     *   dimensions_unit: 'cm',
     *   max_weight: 10,
     *   weight_unit: 'kg',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/package-types/create-a-package-type | API reference}
     */
    create: (params: PackageTypeCreateParams, options?: RequestOptions): Promise<PackageType> =>
      this.request<PackageType>('POST', '/package_types', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const packageType = await client.packageTypes.update('pkgtype_UkLWZg9DAJ', {
     *   max_weight: 15,
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/package-types/update-a-package-type | API reference}
     */
    update: (
      id: string,
      params: PackageTypeUpdateParams,
      options?: RequestOptions,
    ): Promise<PackageType> =>
      this.request<PackageType>('PATCH', `/package_types/${id}`, {
        ...options,
        body: params,
      }),

    /**
     * @example
     * ```ts
     * await client.packageTypes.delete('pkgtype_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/package-types/delete-a-package-type | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/package_types/${id}`, options),
  }

  /**
   * Where this seller stands with the marketplace, one row per currency:
   * earned, paid, still owed, and earnings the payout provider has not yet
   * confirmed. Computed from the ledger, so the rows carry no id.
   */
  readonly balances = {
    /**
     * @example
     * ```ts
     * const { data: balances } = await client.balances.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/earnings/list-balances | API reference}
     */
    list: (options?: RequestOptions): Promise<{ data: Balance[] }> =>
      this.request<{ data: Balance[] }>('GET', '/balances', options),
  }

  /**
   * The figures for this seller's home page: how sales went in a period, and
   * what is waiting on them now.
   */
  readonly dashboard = {
    /**
     * Sales, orders, average order value, units sold and customers, for the
     * period and for each day in it, beside the period before.
     *
     * @example
     * ```ts
     * const sales = await client.dashboard.sales({
     *   since: '2026-01-01',
     *   until: '2026-01-31',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/dashboard/get-sales-figures | API reference}
     */
    sales: (params?: SellerSalesParams, options?: RequestOptions): Promise<ReportingResult> =>
      this.request<ReportingResult>('GET', '/dashboard/sales', {
        ...options,
        params: { ...params },
      }),

    /**
     * Orders to ship, orders with no invoice, and open returns, exchanges and
     * claims, each with the list filter that shows them.
     *
     * @example
     * ```ts
     * const { counters } = await client.dashboard.counters()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/dashboard/list-what-needs-attention | API reference}
     */
    counters: (options?: RequestOptions): Promise<{ counters: DashboardCounter[] }> =>
      this.request<{ counters: DashboardCounter[] }>('GET', '/dashboard/counters', options),
  }

  /**
   * What this seller has earned, order by order — the sale less the
   * marketplace's commission, credited when the goods went out.
   *
   * Read-only: a refund writes a negative reversal row rather than editing
   * the earning. Filter with `q[order_id_eq]` or `q[payout_id_eq]`.
   */
  readonly transfers = {
    /**
     * @example
     * ```ts
     * const { data: transfers } = await client.transfers.list({
     *   payout_id_eq: 'vpo_UkLWZg9DAJ',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/earnings/list-transfers | API reference}
     */
    list: (
      params?: ListParams<SellerTransferFilters, SellerTransferSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Transfer>> =>
      this.request<PaginatedResponse<Transfer>>('GET', '/transfers', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const transfer = await client.transfers.get('vtr_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/earnings/get-a-transfer | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Transfer> =>
      this.request<Transfer>('GET', `/transfers/${id}`, options),
  }

  /**
   * Settlements to this seller, each batching the earnings that accumulated
   * since the last one. Created by the marketplace's sweep and confirmed by
   * the payout provider or the operator, so read-only here.
   */
  readonly payouts = {
    /**
     * @example
     * ```ts
     * const { data: payouts } = await client.payouts.list({
     *   status_eq: 'completed',
     *   sort: '-period_end',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/earnings/list-payouts | API reference}
     */
    list: (
      params?: ListParams<SellerPayoutFilters, SellerPayoutSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Payout>> =>
      this.request<PaginatedResponse<Payout>>('GET', '/payouts', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const payout = await client.payouts.get('vpo_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/earnings/get-a-payout | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Payout> =>
      this.request<Payout>('GET', `/payouts/${id}`, options),
  }

  /**
   * Returns across all of this seller's orders. Each is acted on from the order
   * it belongs to, through `orders.returns`.
   */
  readonly returns = {
    /**
     * @example
     * ```ts
     * const { data: returns } = await client.returns.list({
     *   status_eq: 'requested',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/returns/list-returns | API reference}
     */
    list: (
      params?: ListParams<ReturnFilters, ReturnSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Return>> =>
      this.request<PaginatedResponse<Return>>('GET', '/returns', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),
  }

  /**
   * Exchanges across all of this seller's orders. Each is acted on from the
   * order it belongs to, through `orders.exchanges`.
   */
  readonly exchanges = {
    /**
     * @example
     * ```ts
     * const { data: exchanges } = await client.exchanges.list({
     *   status_eq: 'requested',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/exchanges/list-exchanges | API reference}
     */
    list: (
      params?: ListParams<ExchangeFilters, ExchangeSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Exchange>> =>
      this.request<PaginatedResponse<Exchange>>('GET', '/exchanges', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),
  }

  /**
   * Claims across all of this seller's orders. Each is acted on from the order
   * it belongs to, through `orders.claims`.
   */
  readonly claims = {
    /**
     * @example
     * ```ts
     * const { data: claims } = await client.claims.list({
     *   status_eq: 'open',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/claims/list-claims | API reference}
     */
    list: (
      params?: ListParams<ClaimFilters, ClaimSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Claim>> =>
      this.request<PaginatedResponse<Claim>>('GET', '/claims', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),
  }

  /**
   * Invoices on this seller's orders, and the commission invoices the
   * marketplace issued them. Only an unsent upload on the seller's own order
   * can be deleted or sent again.
   */
  readonly invoices = {
    /**
     * @example
     * ```ts
     * const { data: invoices } = await client.invoices.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/invoices/list-invoices | API reference}
     */
    list: (
      params?: ListParams<InvoiceFilters, InvoiceSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Invoice>> =>
      this.request<PaginatedResponse<Invoice>>('GET', '/invoices', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const invoice = await client.invoices.get('invc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/invoices/get-an-invoice | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Invoice> =>
      this.request<Invoice>('GET', `/invoices/${id}`, options),

    /**
     * @example
     * ```ts
     * await client.invoices.delete('invc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/invoices/delete-an-invoice | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/invoices/${id}`, options),

    /**
     * @example
     * ```ts
     * const invoice = await client.invoices.resend('invc_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/invoices/send-an-invoice-again | API reference}
     */
    resend: (id: string, options?: RequestOptions): Promise<Invoice> =>
      this.request<Invoice>('POST', `/invoices/${id}/resend`, options),
  }

  /**
   * This seller's own policy documents — their returns policy, shipping
   * policy, whatever the marketplace asks them to publish.
   *
   * Addressable by slug as well as prefixed id, matching the storefront.
   */
  readonly policies = {
    /**
     * @example
     * ```ts
     * const { data: policies } = await client.policies.list()
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/policies/list-policies | API reference}
     */
    list: (
      params?: ListParams<PolicyFilters, PolicySort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Policy>> =>
      this.request<PaginatedResponse<Policy>>('GET', '/policies', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const policy = await client.policies.get('returns-policy')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/policies/get-a-policy | API reference}
     */
    get: (idOrSlug: string, options?: RequestOptions): Promise<Policy> =>
      this.request<Policy>('GET', `/policies/${idOrSlug}`, options),

    /**
     * @example
     * ```ts
     * const policy = await client.policies.create({
     *   name: 'Returns Policy',
     *   body: '<p>Return anything unopened within 30 days.</p>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/policies/create-a-policy | API reference}
     */
    create: (params: PolicyCreateParams, options?: RequestOptions): Promise<Policy> =>
      this.request<Policy>('POST', '/policies', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const policy = await client.policies.update('returns-policy', {
     *   body: '<p>Return anything unopened within 60 days.</p>',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/policies/update-a-policy | API reference}
     */
    update: (
      idOrSlug: string,
      params: PolicyUpdateParams,
      options?: RequestOptions,
    ): Promise<Policy> =>
      this.request<Policy>('PATCH', `/policies/${idOrSlug}`, { ...options, body: params }),

    /**
     * @example
     * ```ts
     * await client.policies.delete('returns-policy')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/policies/delete-a-policy | API reference}
     */
    delete: (idOrSlug: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/policies/${idOrSlug}`, options),
  }

  /**
   * Bulk-listing this seller's catalog from a CSV.
   *
   * The flow is the operator's: upload the file with `files.upload()`,
   * `create()` the import from the returned `signed_id`, and the response
   * comes back in the `mapping` state carrying `schema_fields`, `csv_headers`,
   * a `sample_row` and the auto-assigned `mappings`. Adjust those and call
   * `completeMapping(id)` to start processing, then poll `get(id)` while
   * `status` is `completed_mapping`/`processing` (`completed`/`failed` are
   * terminal). Failed rows are listed via
   * `rows.list(id, { status_eq: 'failed' })` and re-run with
   * `retryFailedRows(id)`.
   *
   * Products only, and what an import creates is a draft: a seller reaches
   * `active` through review, never by uploading.
   */
  readonly imports = {
    /**
     * @example
     * ```ts
     * const { data: imports } = await client.imports.list({
     *   status_eq: 'completed',
     *   sort: '-created_at',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/imports/list-imports | API reference}
     */
    list: (
      params?: ListParams<ImportFilters, ImportSort>,
      options?: RequestOptions,
    ): Promise<PaginatedResponse<Import>> =>
      this.request<PaginatedResponse<Import>>('GET', '/imports', {
        ...options,
        params: params ? transformListParams(params) : undefined,
      }),

    /**
     * @example
     * ```ts
     * const productImport = await client.imports.get('imp_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/imports/get-an-import | API reference}
     */
    get: (id: string, options?: RequestOptions): Promise<Import> =>
      this.request<Import>('GET', `/imports/${id}`, options),

    /**
     * @example
     * ```ts
     * const productImport = await client.imports.create({
     *   type: 'products',
     *   attachment_signed_id: 'eyJfcmFpbHMiOnsiZGF0YSI6MTIzLCJwdXIiOiJibG9iX2lkIn19--4b9d',
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/imports/create-an-import | API reference}
     */
    create: (params: ImportCreateParams, options?: RequestOptions): Promise<Import> =>
      this.request<Import>('POST', '/imports', { ...options, body: params }),

    /**
     * @example
     * ```ts
     * const productImport = await client.imports.completeMapping('imp_UkLWZg9DAJ', {
     *   mappings: [{ schema_field: 'name', file_column: 'Product name' }],
     * })
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/imports/complete-mapping-and-start-processing | API reference}
     */
    completeMapping: (
      id: string,
      params?: ImportCompleteMappingParams,
      options?: RequestOptions,
    ): Promise<Import> =>
      this.request<Import>('PATCH', `/imports/${id}/complete_mapping`, {
        ...options,
        body: params ?? {},
      }),

    /**
     * @example
     * ```ts
     * const productImport = await client.imports.retryFailedRows('imp_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/imports/retry-failed-rows | API reference}
     */
    retryFailedRows: (id: string, options?: RequestOptions): Promise<Import> =>
      this.request<Import>('PATCH', `/imports/${id}/retry_failed_rows`, options),

    /**
     * @example
     * ```ts
     * await client.imports.delete('imp_UkLWZg9DAJ')
     * ```
     * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/imports/delete-an-import | API reference}
     */
    delete: (id: string, options?: RequestOptions): Promise<void> =>
      this.request<void>('DELETE', `/imports/${id}`, options),

    rows: {
      /**
       * @example
       * ```ts
       * const { data: rows } = await client.imports.rows.list('imp_UkLWZg9DAJ', {
       *   status_eq: 'failed',
       * })
       * ```
       * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/imports/list-import-rows | API reference}
       */
      list: (
        importId: string,
        params?: ListParams<ImportRowFilters, ImportRowSort>,
        options?: RequestOptions,
      ): Promise<PaginatedResponse<ImportRow>> =>
        this.request<PaginatedResponse<ImportRow>>('GET', `/imports/${importId}/rows`, {
          ...options,
          params: params ? transformListParams(params) : undefined,
        }),
    },
  }
}

/**
 * API shorthand for an import type, not the Ruby class name.
 *
 * One member today: products are the only dataset a seller owns. Customers
 * belong to the marketplace, and translations of catalog copy are its
 * merchandising — the Seller API refuses both.
 */
export type SellerImportType = 'products'

export interface ImportMappingParam {
  /** Canonical schema field name (see `Import.schema_fields[].name`). */
  schema_field: string
  /** CSV header to read the field from; `null` unmaps the field. */
  file_column: string | null
}

/** What a seller may write on one of their stock locations. */
export interface DeliveryZoneListParams extends ListParams {
  /** Only zones under this delivery profile. */
  delivery_profile_id?: string
  [key: string]: unknown
}

/** One way a delivery method can be priced. */
export interface DeliveryCalculatorType {
  type: string
  name: string
  /** JSON Schema of the calculator's `preferences`. */
  schema: PreferenceSchema
}

/** One condition a seller may put on their own method. */
export interface DeliveryMethodRuleType {
  type: string
  name: string
  description: string
  /** JSON Schema of the rule's `preferences`. */
  schema: PreferenceSchema
}

/** The period and currency the sales figures cover. */
export interface SellerSalesParams {
  /** First day, as an ISO 8601 date in the store's time zone. Defaults to 30 days ago. */
  since?: string
  /** Last day, as an ISO 8601 date in the store's time zone. Defaults to today. */
  until?: string
  /** A currency the store sells in. Defaults to the store's own. */
  currency?: CodeInput<CurrencyCode>
}

/**
 * The datasets a seller may export.
 *
 * Deliberately narrower than the operator's list: only records that can be
 * narrowed to one seller are offered, since that narrowing is what keeps one
 * seller's file free of another's rows.
 */
export type SellerExportType = SellerExportCreateParams['type']

/** A country as the address form needs it. Name it from `iso` with `Intl.DisplayNames`. */
export type SellerCountry = Country

/** What `/seller/onboarding` answers. */
export interface OnboardingResponse {
  /** The seller's lifecycle status, e.g. `onboarding`, `ready_for_review`. */
  status: string
  /**
   * Optional requirements included — this is how far along, not how close to
   * approval. Just the two counts: a percentage is arithmetic over them, and a
   * copy here would be a second definition of the same fact.
   */
  progress: { done: number; total: number }
  requirements: RequirementStatus[]
}

/** The fields a seller may set on their own product. */
/** What `/seller/me` answers. */
/**
 * One CanCanCan rule, in the shape the panels' `<Can>` reads. Identical to
 * the Admin API's, on purpose: the framework's permission model is one
 * implementation, so its input has to be too.
 */
export interface PermissionRule {
  /** true for `can`, false for `cannot` */
  allow: boolean
  /** Action names, e.g. ["read", "update"] or ["manage"] */
  actions: string[]
  /** Subject short names, e.g. ["product"] or ["all"] */
  subjects: string[]
  /** The rule carries per-record conditions the API will still enforce. */
  has_conditions: boolean
}

export interface MeResponse {
  /**
   * `Account` rather than `TeamMember`: reading your own record also shows
   * the panel language you chose, which the team list does not publish about
   * a colleague.
   */
  user: Account
  sellers: SellerSummary[]
  /**
   * The marketplace's own settings that shape what the panel lets a seller
   * do — whether sellers may upload digital files, and of which types.
   */
  store: Store
  /** Empty until a seller is named — capability is per seller. */
  permissions: PermissionRule[]
  permission_keys: string[]
}

/**
 * `client.me`: an object with `get` and `update`, which is also callable as
 * `client.me()` — the 1.0.0-beta.1/beta.2 form — for backwards compatibility.
 */
export interface MeResource {
  /** @deprecated Use `me.get()` instead. Calling `me()` directly will be removed in a future release. */
  (options?: RequestOptions): Promise<MeResponse>
  /**
   * Reads the signed-in person, the sellers they may act for, and their permissions.
   *
   * @example
   * ```ts
   * const me = await client.me.get()
   * ```
   * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/account/current-user | API reference}
   */
  get(options?: RequestOptions): Promise<MeResponse>
  /**
   * Edits the signed-in person's own account — the name and photo their
   * team sees, and the panel's language. Not the seller business they act
   * for: that is `profile.update`.
   *
   * `avatar` takes a direct-upload signed id to set the photo, or `null` to
   * remove it; omitting it leaves the current one alone.
   *
   * @example
   * ```ts
   * const me = await client.me.update({
   *   first_name: 'Jane',
   *   last_name: 'Doe',
   *   selected_locale: 'en',
   * })
   * ```
   * @see {@link https://spreecommerce.org/docs/api-reference/seller-api/account/update-your-account | API reference}
   */
  update(params: AccountUpdateParams, options?: RequestOptions): Promise<MeResponse>
}
