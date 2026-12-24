# What a store's back office is made of, in the order the permission pickers
# show it. Registration order IS picker order. The seller panel's own
# scopes come last, listed for the seller audience alone — staff never
# see them.
#
# Only the vocabulary lives here. How keys resolve, activate and expand is
# Spree::PermissionConfiguration; what a role actually holds is data.
module Spree
  class PermissionConfiguration
    module DefaultCatalog
      # The core vocabulary — one entry per Admin API scope scope. Resources
      # are lambdas so model classes resolve at activation, not load, time.
      # rubocop:disable Metrics/MethodLength
      def self.register(catalog)
        catalog.register_scope(:dashboard, group: :analytics, resources: -> { [:dashboard] },
                                           write: false, audiences: %i[store seller])

        # Semantic reporting (docs/plans/6.0-analytics-semantic-layer.md). Staff
        # only until seller queries get a compiler-forced seller scope.
        catalog.register_scope(:reports, group: :analytics,
                                         resources: -> { [:reports, Spree::SavedReport, Spree::Exports::Report] })

        catalog.register_scope(:orders, group: :orders, audiences: %i[store seller], resources: -> {
          [Spree::Order, Spree::OrderGroup, Spree::LineItem, Spree::TaxLine, Spree::Discount, Spree::Fee,
           Spree::Return, Spree::Exchange, Spree::Claim, Spree::OrderChange, Spree::Activity, Spree::TaxIdentifier,
           Spree::CustomField, Spree::DigitalLink, Spree::Invoice, Spree::InvoiceRequest, Spree::OrderDocument, Spree::Cart]
        })
        catalog.register_scope(:payments, group: :orders, resources: -> { [Spree::Payment, Spree::PaymentSplit] })
        catalog.register_scope(:fulfillments, group: :orders, audiences: %i[store seller], resources: -> {
          [Spree::Fulfillment, Spree::ShippingLabel, Spree::Delivery]
        })
        catalog.register_scope(:refunds, group: :orders, resources: -> { [Spree::Refund] })
        # Staff only: a seller's share of a renewal is an ordinary order, and
        # the subscription itself belongs to the marketplace's customer
        # (docs/plans/6.2-subscriptions.md). Plans ride `products`.
        catalog.register_scope(:subscriptions, group: :orders,
                                               resources: -> { [Spree::Subscription, Spree::SubscriptionItem, Spree::SubscriptionCycle] })

        # `Spree::Import` and its rows are resources here because a CSV import is
        # a bulk product write and nothing else — which is the same reasoning
        # that makes `write_<scope>` the key gating every import endpoint
        # (see Spree::Import.required_scope). Without them CanCanCan denies a
        # principal whose capability comes from catalog keys alone, which is
        # every seller: the key gate would pass on `write_products` and the
        # `authorize!` immediately behind it would refuse.
        #
        # An operator is unaffected either way — the `admin` role grants
        # `can :manage, :all` and never consults this list.
        catalog.register_scope(:products, group: :catalog, audiences: %i[store seller], resources: -> {
          [Spree::Product, Spree::Variant, Spree::OptionType,
           Spree::OptionValue, Spree::Price, Spree::PriceList, Spree::PriceRule,
           Spree::Catalog, Spree::CatalogProduct, Spree::SubscriptionPlan, Spree::SubscriptionPlanProduct,
           Spree::CatalogAssignment, Spree::CustomField, Spree::DigitalAsset,
           Spree::Import, Spree::ImportRow]
        })

        # Its own scope so a seller can be granted the read without the
        # write, but the write key has to exist: the operator's endpoint serves
        # create/update/destroy, and a scope declared `write: false` has no
        # `write_product_types` for that gate to accept — every scoped key and
        # every non-admin staff role would 403
        # (docs/plans/6.0-seller-product-submission.md). Sellers hold the read
        # alone; `grantable_keys` is what bounds them, not the catalog.
        catalog.register_scope(:product_types, group: :catalog,
                                               audiences: %i[store seller], read_only_for: %i[seller],
                                               resources: -> { [Spree::ProductType] })

        # Which channels carry a product is marketplace merchandising, so this
        # is closed to the seller audience entirely — a seller lists, the
        # marketplace distributes, and the seller branch serializes no
        # publication at all.
        #
        # Publishing is written through the products endpoint rather than one of
        # its own, so `write_publishing` gates nothing today; what this
        # registration does is take `ProductPublication` out of the `products`
        # resource list, which is what a seller's role would otherwise reach. A
        # staff role that manages publications needs this key alongside
        # `write_products`.
        catalog.register_scope(:publishing, group: :catalog, resources: -> {
          [Spree::ProductPublication]
        })

        # Media is its own scope because a file is no longer a product's
        # alone: one row can be placed on a category or collection, and the
        # library lists, traces and deletes across all of them. Reaching a file
        # *through* a product still needs only `products` — the nested gallery
        # endpoints are that product's own media — but enumerating the library,
        # asking where a file is used, or deleting one everywhere is this key.
        catalog.register_scope(:media, group: :catalog, audiences: %i[store seller], resources: -> {
          [Spree::Media]
        })
        catalog.register_scope(:categories, group: :catalog, resources: -> {
          [Spree::Category, Spree::ProductCategory]
        })
        catalog.register_scope(:collections, group: :catalog, resources: -> {
          [Spree::Collection, Spree::ProductCollection, Spree::CollectionRule, Spree::CollectionPublication,
           Spree::CollectionExclusion]
        })
        catalog.register_scope(:stock, group: :catalog, audiences: %i[store seller], resources: -> {
          [Spree::StockLevel, Spree::StockLocation, Spree::StockMovement,
           Spree::StockTransfer, Spree::StockTransferItem, Spree::StockReservation,
           Spree::StockReceipt, Spree::StockReceiptItem]
        })

        # Buying goods in, which is a different job from moving the goods you
        # already have: `write_stock` must not also mean "may place orders with
        # suppliers" (docs/plans/6.0-inventory-operations.md). Closed to the
        # seller audience — a marketplace seller does not purchase on the
        # operator's account.
        catalog.register_scope(:purchasing, group: :catalog, resources: -> {
          [Spree::Supplier, Spree::PurchaseOrder, Spree::PurchaseOrderItem,
           Spree::StockReceipt, Spree::StockReceiptItem]
        })

        catalog.register_scope(:customers, group: :customers, resources: -> {
          [Spree.customer_class, Spree::Address, Spree::CreditCard, Spree::PaymentSource, Spree::CustomerGroup,
           Spree::Company, Spree::CompanyMembership,
           Spree::CompanyInvitation, Spree::CompanyRole,
           Spree::TaxIdentifier, Spree::TaxExemptionCertificate,
           # GDPR records are about a customer and read alongside one, so they
           # ride the same key rather than becoming a scope of their own.
           Spree::DataRequest, Spree::ConsentRecord,
           Spree::CustomField,
           # A customer's timeline, as the orders scope covers an order's.
           Spree::Activity]
        })

        # Running the marketplace: admitting sellers, approving them, suspending
        # them. Deliberately not opened to the seller audience — a seller
        # administering other sellers is the one thing this key must not allow.
        # The seller records themselves, plus what the marketplace asks of them
        # before admitting them: who decides admission is who admits, so the
        # checklist rides the same key rather than becoming a settings matter.
        catalog.register_scope(:sellers, group: :sellers, resources: -> {
          [Spree::Seller, Spree::SellerRequirement, Spree::SellerRequirementSubmission]
        })

        # What the marketplace charges its sellers. Its own scope rather than
        # part of `settings`, and closed to the seller audience for the same
        # reason `sellers` is: a seller must never be able to read, let alone
        # set, what anyone is charged.
        catalog.register_scope(:commissions, group: :sellers, resources: -> {
          [Spree::CommissionRate, Spree::CommissionRule, Spree::CommissionLine]
        })

        # What the marketplace owes its sellers, and what it has sent them.
        # Separate from `commissions` because they are opposite directions of the
        # same relationship, and a finance operator often needs one without the
        # other. Closed to the seller audience: a seller reads their own earnings
        # through their own branch, scope-fetched, never through a key that could
        # reach the whole ledger.
        catalog.register_scope(:payouts, group: :sellers, resources: -> {
          [Spree::SellerTransfer, Spree::SellerPayout]
        })

        # Stored value is not a promotion and not an order: a gift card or a
        # store credit is prepaid money the store owes. Its own group, mirroring
        # the dashboard's Loyalty nav. The KEY names are unchanged, so roles
        # created before the move keep working.
        catalog.register_scope(:gift_cards, group: :loyalty, resources: -> {
          [Spree::GiftCard, Spree::GiftCardBatch]
        })
        catalog.register_scope(:store_credits, group: :loyalty, resources: -> {
          [Spree::StoreCredit, Spree::StoreCreditEvent]
        })

        catalog.register_scope(:promotions, group: :marketing, resources: -> {
          [Spree::Promotion, Spree::PromotionRule, Spree::PromotionAction,
           Spree::PromotionCategory, Spree::CouponCode, Spree::CustomField]
        })

        catalog.register_scope(:settings, group: :settings, resources: -> {
          [Spree::Store, Spree::PaymentMethod, Spree::PaymentMethodRule, Spree::Gateway,
           Spree::DeliveryZone, Spree::DeliveryZoneMember,
           Spree::StockLocation, Spree::DeliveryProfile,
           Spree::Market, Spree::BusinessEntity, Spree::TaxCategory, Spree::TaxRate,
           Spree::RefundReason, Spree::ReturnReason, Spree::ClaimReason,
           Spree::OrderCancellationReason, Spree::TaxExemptionReason, Spree::Channel,
           Spree::OrderRoutingRule, Spree::CustomFieldDefinition, Spree::CustomFieldChoice, Spree::Policy,
           Spree::DataFeed, Spree::DataFeedFile]
        })

        # How goods actually get shipped and what that costs. Its own scope
        # rather than part of `settings` because on a marketplace a seller owns
        # their own methods, and `settings` is never seller-grantable — the rest
        # of what it covers is store-wide administration
        # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
        #
        # The profiles and zones these methods hang off stay in `settings`: the
        # marketplace defines that vocabulary and a seller only reads it.
        catalog.register_scope(:delivery_methods, group: :settings, audiences: %i[store seller], resources: -> {
          [Spree::DeliveryMethod, Spree::DeliveryMethodRule, Spree::DeliveryMethodService]
        })

        # What goods are packed into: the marketplace's boxes and cartons, and
        # each seller's own. Its own scope rather than part of `settings` for
        # the same reason `delivery_methods` is — a seller owns their packaging
        # and `settings` is never seller-grantable
        # (docs/plans/6.0-seller-package-types.md).
        catalog.register_scope(:package_types, group: :settings, audiences: %i[store seller], resources: -> {
          [Spree::PackageType]
        })
        catalog.register_scope(:webhooks, group: :settings, resources: -> {
          [Spree::WebhookEndpoint, Spree::WebhookDelivery]
        })
        # Separate from settings: a template writes what every customer receives,
        # links included, so managing store settings does not grant it.
        catalog.register_scope(:email_templates, group: :settings, resources: -> {
          [Spree::EmailTemplate, Spree::EmailTemplateDraft, Spree::EmailTemplateRevision]
        })
        catalog.register_scope(:integrations, group: :settings, resources: -> { [Spree::Integration, Spree::IntegrationLog] })

        # Sits with the other sensitive access grants rather than under
        # settings: a task can rewrite any data in the install, so out of the
        # box only the admin role holds it (docs/plans/6.0-maintenance-tasks.md).
        catalog.register_scope(:maintenance_tasks, group: :access, resources: -> {
          [Spree::MaintenanceTaskRun, :maintenance_task]
        })

        # The CORS allowlist is a credential as much as a key is: an origin on
        # it may call the cookie-authenticated refresh endpoint from a browser
        # and read back any signed-in admin's access token. So it sits with
        # API keys rather than settings, under a scope a delegated OAuth token
        # never holds.
        catalog.register_scope(:api_keys, group: :access, resources: -> { [Spree::ApiKey, Spree::AllowedOrigin] })
        # Connecting an AI agent hands a third party a standing credential to
        # the store, so it is its own permission rather than part of settings
        # — a merchandiser who may edit a delivery zone is not thereby someone
        # who may connect Claude to the back office.
        catalog.register_scope(:oauth_applications, group: :access, resources: -> { [Spree::OauthApplication] })
        catalog.register_scope(:staff, group: :access, resources: -> {
          [Spree.admin_user_class, Spree::Invitation, Spree::Role, Spree::RoleUser]
        })

        # The seller panel's own scopes. Their audience is the seller alone,
        # so they grant a seller's role what it needs while staying out of the
        # staff permission picker, where a store role could never usefully
        # hold them.

        # A seller editing their own record: profile, branding, addresses,
        # onboarding.
        #
        # A symbol resource, not `Spree::Seller`: that class belongs to `sellers`
        # above — the operator's key — and claiming it twice would make
        # `scope_for_resource` answer by registration order, besides letting a
        # seller's key manage seller records generally. A symbol grants a real
        # `can` rule (so `authorize!` on the seller branch resolves) while
        # staying invisible to `scope_for_resource`, which matches Classes
        # only. Which seller they may touch is still `current_seller`
        # scope-fetching, never an ability rule.
        catalog.register_scope(:seller_profile, group: :seller, resources: -> { [:seller_profile] },
                                                audiences: %i[seller])

        # Who is on a seller's team: members, invitations and their acceptance
        # links. Its own key so an owner can let someone run the profile
        # without letting them hire. A symbol for the reason `seller_profile`
        # is one. Roles saved before this key existed reach it through
        # `seller_profile` (see Spree::Role#permissions).
        catalog.register_scope(:seller_team, group: :seller, resources: -> { [:seller_team] },
                                             audiences: %i[seller])

        # A seller reading their own books: balance, earnings, settlements.
        #
        # Its own key rather than part of `seller_profile`, so an owner can hand
        # a packing teammate the orders without the money. Read-only, and a
        # symbol for the reason `seller_profile` is one: the ledger classes
        # belong to `payouts`, the operator's key. Which rows a seller reads is
        # `current_seller` scope-fetching on their own branch.
        catalog.register_scope(:seller_earnings, group: :seller, resources: -> { [:seller_earnings] },
                                                 write: false, audiences: %i[seller])

        # What a company member may do on the storefront, for their company
        # and the companies below it (docs/plans/6.2-company-member-roles.md).
        # Held by Spree::CompanyRole rows, never by staff roles, so the
        # audience is the company alone. Symbols for the reason the seller
        # scopes use them: a model class here would let `scope_for_resource`
        # answer a staff question with a company key.
        catalog.register_scope(:company_profile, group: :company, resources: -> { [:company_profile] },
                                                 audiences: %i[company])
        catalog.register_scope(:company_addresses, group: :company, resources: -> { [:company_addresses] },
                                                   audiences: %i[company])
        # Buying for the company. `read_company_carts` follows from the
        # catalog's grammar and grants nothing in core.
        catalog.register_scope(:company_carts, group: :company, resources: -> { [:company_carts] },
                                               audiences: %i[company])
        # Everyone's orders for the company, not only one's own.
        catalog.register_scope(:company_orders, group: :company, resources: -> { [:company_orders] },
                                                write: false, audiences: %i[company])
        catalog.register_scope(:company_members, group: :company, resources: -> { [:company_members] },
                                                 audiences: %i[company])
      end
      # rubocop:enable Metrics/MethodLength
    end
  end
end
