Spree::Core::Engine.add_routes do
  namespace :api, defaults: { format: 'json' } do
    # A JSON API has no form pages, so no resource gets `new` or `edit` routes.
    namespace :v3, except: [:new, :edit] do
      # What each API is, how to authenticate, and its OpenAPI document.
      # Unauthenticated: a client that has not found the docs has no key yet.
      get '/', to: 'discovery#index', as: :index
      Spree::Api::ReferenceDocument::APIS.each do |api|
        get api, to: 'discovery#show', defaults: { api: api }, as: "#{api}_index"
        get "#{api}/openapi.yaml", to: 'discovery#openapi', defaults: { api: api }, format: false, as: "#{api}_openapi"
      end

      namespace :store do
        # Authentication
        post 'auth/login', to: 'auth#create'
        post 'auth/refresh', to: 'auth#refresh'
        post 'auth/logout', to: 'auth#logout'

        # Markets
        resources :markets, only: [:index, :show] do
          get :resolve, on: :collection
          resources :countries, only: [:index, :show], controller: 'markets/countries'
        end

        # Countries, Currencies, Locales (flat, market-aware)
        resources :countries, only: [:index, :show]
        resources :currencies, only: [:index]
        resources :locales, only: [:index]
        resources :tax_identifier_kinds, only: [:index]
        resources :tax_exemption_reasons, only: [:index]

        # Current channel context (never a list — see Store::ChannelController)
        resource :channel, only: [:show], controller: 'channel'

        # Current store context (name and default SEO metadata, localized)
        resource :store, only: [:show], controller: 'store'

        # Catalog
        resources :products, only: [:index, :show] do
          collection do
            get :filters, to: 'products/filters#index'
          end
        end
        # Public seller profiles. Read-only, and only sellers a shopper can
        # actually buy from — see Store::SellersController.
        resources :sellers, only: [:index, :show], id: /.+/

        resources :categories, only: [:index, :show], id: /.+/
        resources :collections, only: [:index, :show] do
          resources :products, controller: 'collections/products', only: [:index]
        end

        # Carts
        resources :carts, only: [:index, :show, :create, :update, :destroy] do
          member do
            patch :associate
            post :complete
          end
          resources :addresses, only: [:index], controller: 'carts/addresses'
          resources :items, only: [:create, :update, :destroy], controller: 'carts/items'
          resources :discount_codes, only: [:create, :destroy], controller: 'carts/discount_codes'
          resources :gift_cards, only: [:create, :destroy], controller: 'carts/gift_cards'
          resources :fulfillments, only: [:update], controller: 'carts/fulfillments'
          resources :payments, only: [:create], controller: 'carts/payments'
          resources :payment_sessions, only: [:create, :show, :update], controller: 'carts/payment_sessions' do
            patch :complete, on: :member
          end
          resource :store_credits, only: [:create, :destroy], controller: 'carts/store_credits'
          resource :tax_identifier, only: [:show, :update, :destroy], controller: 'carts/tax_identifiers'
          resource :po_document, only: [:show, :create, :destroy], controller: 'carts/po_documents'
          resource :token, only: [:update], controller: 'carts/tokens'
        end

        # Delivery methods (pickup discovery)
        resources :delivery_methods, only: [:index, :show] do
          member do
            get :pickup_locations
            get :pickup_points
          end
        end

        # Orders (single order lookup, guest-accessible via order token)
        resources :orders, only: [:show] do
          # Customer self-service returns — opening and viewing only; the
          # merchant approves, receives and refunds through the Admin API.
          resources :returns, only: [:index, :show, :create], controller: 'orders/returns' do
            get :label, on: :member
          end
          resources :claims, only: [:index, :show, :create], controller: 'orders/claims'
          # Read-only — the registration frozen onto the order at completion.
          resource :tax_identifier, only: [:show], controller: 'orders/tax_identifiers'
          # The buyer's invoices, read-only; asking for one is a request.
          resources :invoices, only: [:index], controller: 'orders/invoices' do
            get :download, on: :member
          end
          resources :invoice_requests, only: [:index, :create], controller: 'orders/invoice_requests'
          # Paperwork staff made visible, plus what the buyer added.
          resources :documents, only: [:index, :create], controller: 'orders/documents' do
            get :download, on: :member
            post :upload, on: :collection
          end
        end

        # Payment methods AI agents can pay with, for a store's agent profile
        resources :agent_payment_methods, only: [:index]

        # Policies (return policy, privacy policy, terms of service, etc.)
        resources :policies, only: [:index, :show]

        # Custom fields shoppers fill in at checkout, registration and in their account
        resources :custom_field_definitions, only: [:index]

        # Password Resets (top-level, no auth required)
        resources :password_resets, only: [:create, :update], controller: 'customer/password_resets'

        # Email Confirmations (top-level, no auth required)
        resources :email_confirmations, only: [:create, :update], controller: 'customer/email_confirmations'

        # Customers
        resources :customers, only: [:create]

        # Newsletter Subscriptions
        # - create + verify + request_unsubscribe are guest-accessible
        # - destroy accepts either an unsubscribe token (from email links) or JWT auth
        # A signed-in customer reads their own subscription (and its id) off the
        # `newsletter_subscriber` association on GET /customers/me.
        resources :newsletter_subscribers, only: [:create, :destroy] do
          collection do
            post :verify
            post :request_unsubscribe
          end
        end

        # A customer's consent to connect an application to their account.
        namespace :oauth do
          resource :authorize, only: [:show, :create, :destroy], controller: 'authorizations'
          # The storefront hands an agent's token requests on to these.
          post :token, to: 'tokens#create'
          post :revoke, to: 'tokens#revoke'
        end

        # Current customer profile and nested resources (/customers/me/...)
        namespace :customer, path: 'customers/me' do
          get '/', action: :show, controller: '/spree/api/v3/store/customers'
          patch '/', action: :update, controller: '/spree/api/v3/store/customers'

          resources :orders, only: [:index, :show]
          resources :addresses, only: [:index, :show, :create, :update, :destroy]
          resources :credit_cards, only: [:index, :show, :destroy]
          resources :gift_cards, only: [:index, :show]
          resources :store_credits, only: [:index, :show]
          # Plural for the list a checkout page offers; singular for reading or
          # upserting one kind without knowing whether it exists yet.
          resources :tax_identifiers, only: [:index], controller: 'tax_identifiers'
          resource :tax_identifier, only: [:show, :update, :destroy], controller: 'tax_identifiers'
          resources :digital_links, only: [:index, :show]
          # GDPR subject rights the customer exercises for themselves — a copy
          # of their data, or its erasure.
          resources :data_requests, only: [:index, :show, :create]
          # Applications the customer connected to their account.
          resources :oauth_grants, only: [:index, :destroy]
          resources :payment_setup_sessions, only: [:create, :show] do
            patch :complete, on: :member
          end
        end

        # Company self-service — the buyer's organization directory
        # (docs/plans/6.0-b2b-companies-and-catalogs.md). Authorization is
        # standing plus the permission keys of the caller's company roles,
        # through the storefront access policy
        # (docs/plans/6.2-company-member-roles.md).
        get 'account/companies', to: 'account/companies#index'

        # POST registers a company and makes the caller its Admin
        # (docs/plans/6.2-b2b-company-self-registration.md).
        resources :companies, only: [:index, :create, :show, :update] do
          resources :addresses, only: [:index, :create, :update, :destroy],
                                controller: 'companies/addresses'
          # POST takes customer_email — a membership for an existing customer,
          # an invitation otherwise.
          resources :members, only: [:index, :create, :update, :destroy], controller: 'companies/members'
          # The company's tax numbers, addressed by kind like the customer's.
          resources :tax_identifiers, only: [:index], controller: 'companies/tax_identifiers'
          resource :tax_identifier, only: [:show, :update, :destroy], controller: 'companies/tax_identifiers'
          # Sent by members, decided by staff. DELETE takes one back.
          resources :tax_exemption_certificates, only: [:index, :show, :create, :destroy],
                                                 controller: 'companies/tax_exemption_certificates' do
            collection { post :upload }
            member { get :download }
          end
          # The roles a member manager may give, read only.
          resources :roles, only: [:index], controller: 'companies/roles'
          # DELETE revokes the invitation rather than erasing the record.
          resources :invitations, only: [:index, :destroy], controller: 'companies/invitations'
          # Completed purchases across the node's subtree, read only: anything
          # that changes an order stays under /orders, with whoever placed it.
          resources :orders, only: [:index, :show], controller: 'companies/orders' do
            resources :invoices, only: [:index], controller: 'companies/orders/invoices' do
              get :download, on: :member
            end
            resources :documents, only: [:index], controller: 'companies/orders/documents' do
              get :download, on: :member
            end
          end
        end

        # The invitee has no company yet — and no account — so the token flow
        # is deliberately top-level and unauthenticated, unlike everything
        # else about a company, which is reached through the node.
        get 'company_invitations/:token', to: 'company_invitations#show', as: :company_invitation_lookup
        post 'company_invitations/:token/accept', to: 'company_invitations#accept'

        # Wishlists
        resources :wishlists do
          resources :items, only: [:create, :update, :destroy], controller: 'wishlist_items'
        end

        # Digital Downloads
        # Access via token in URL
        get 'digital_links/:token', to: 'digital_links#show', as: :digital_link_download
        # Token-addressed so the emailed link works from a device that was
        # never signed in.
        get 'data_requests/:token/download', to: 'data_request_downloads#show', as: :data_request_download
        # Addressed by the confirmation token emailed to the address a
        # customer's own request names, for the same reason.
        get 'data_requests/:token', to: 'data_requests#show', as: :data_request
        post 'data_requests/:token/confirmation', to: 'data_request_confirmations#create', as: :data_request_confirmation
        # Legacy path — emailed and bookmarked URLs outlive the rename. Removed in 6.5.
        get 'digitals/:token', to: 'digital_links#show', as: :digital_download

        # Product feeds, for a server-side key
        resources :data_feeds, only: [:show], param: :slug
        # Keyless legacy feed URL. Removed in 6.5.
        resources :feeds, only: [:show], param: :slug
      end

      namespace :admin do
        # Mounts a nested `custom_fields` resource on parents that include
        # Spree::HasCustomFields. See docs/plans/5.4-6.0-custom-fields-rename.md.
        concern :custom_fieldable do
          resources :custom_fields
        end

        # Mounts a read-only nested `translations` matrix on parents in the
        # Spree.translatable_resources registry. Writes go through the batch
        # endpoint (POST /translations/batch). One generic controller serves
        # every translatable model. See docs/plans/5.5-6.0-resource-translations-api.md.
        concern :translatable do
          resources :translations, only: [:index], controller: 'translations'
        end

        # Mounts the uniform nested products surface on parents that curate
        # products (categories, collections, catalogs, price lists). Bulk by
        # design: POST adds and DELETE removes any number of products in one
        # request. `positioned: true` adds per-member reposition where the
        # membership carries a manual order. See
        # Spree::Api::V3::Admin::ProductMembership.
        concern :product_membership do |options|
          resources :products, controller: options.fetch(:controller), only: [:index, :create] do
            patch :reposition, on: :member if options[:positioned]
          end
          delete 'products', to: "#{options.fetch(:controller)}#destroy"
        end

        # Definitions are per resource type, not per instance.
        resources :custom_field_definitions, concerns: [:translatable] do
          collection do
            # What a definition can be attached to, from the registry.
            get :resource_types
          end
        end

        # Translation discovery: the translatable-resources registry and the
        # store's supported locales. See docs/plans/5.5-6.0-resource-translations-api.md.
        resources :translatable_resources, only: [:index]
        resources :locales, only: [:index]

        # Atomic multi-record translation upsert (e.g. an option type + all its
        # option values in one save). Flat list of independent registry writes.
        post 'translations/batch', to: 'translations/batches#create'

        # Translation coverage across a whole resource type (?resource_type=),
        # driving the centralized Translations page's grid.
        get 'translations', to: 'translations_coverage#index'

        # Authentication
        post 'auth/login', to: 'auth#create'
        post 'auth/refresh', to: 'auth#refresh'
        post 'auth/logout', to: 'auth#logout'

        # Provider discovery + SSO callback — unauthenticated; both are used
        # before a session exists. Discovery drives the dashboard login page.
        get 'auth/providers', to: 'auth#providers'
        get 'auth/callback/:provider', to: 'auth#callback'

        # Public invitation acceptance — unauthenticated; the prefixed ID +
        # token in the URL act as the credential. Mounted under `auth/` so
        # the issued refresh-token cookie's path matches `/auth/refresh`.
        get 'auth/invitations/:id/lookup', to: 'invitation_acceptances#lookup'
        post 'auth/invitations/:id/accept', to: 'invitation_acceptances#accept'

        # First-run setup — unauthenticated; the one-time setup token is the
        # credential, and the flow self-disables once any admin user exists.
        get 'auth/setup', to: 'setup#show'
        get 'auth/setup/countries', to: 'setup#countries'
        post 'auth/setup', to: 'setup#create'

        # Public password reset — unauthenticated; the token is the credential.
        # Mounted under `auth/` so the refresh-token cookie issued on success
        # shares its path with `/auth/refresh`.
        post 'auth/password_resets', to: 'password_resets#create'
        patch 'auth/password_resets/:id', to: 'password_resets#update'

        # OAuth 2.1 consent, read and decided by the dashboard. The admin's
        # own session authorizes it: a secret key may authenticate here but
        # can never grant authority on a person's behalf.
        namespace :oauth do
          get 'authorize', to: 'authorizations#show'
          post 'authorize', to: 'authorizations#create'
          delete 'authorize', to: 'authorizations#destroy'

          # The OAuth clients registered against this store. Deleting one
          # removes the registration; revoking a connection is the nested
          # `tokens` resource, because that is what revoking deletes.
          #
          # Tokens are plural and addressable: a store registers a client once
          # and every staff member connects to that same registration, so the
          # live tokens are who is connected. Revoking one has to cut off that
          # person and leave their colleagues working.
          resources :applications, except: :show do
            resources :tokens, only: %i[index destroy], controller: 'application_tokens'
          end
        end

        # Semantic reporting (docs/plans/6.0-analytics-semantic-layer.md)
        namespace :reporting do
          post :query
          get :schema
          resources :saved_reports, only: %i[index show create update destroy]
        end

        # Dashboard (point-in-time counts registered on Spree.reporting)
        namespace :dashboard do
          get :counters
        end

        # Current admin user + permissions (for UI permission checks)
        get 'me', to: 'me#show'
        # Self-service profile updates (e.g. the admin's own UI language)
        patch 'me', to: 'me#update'

        resource :updates, only: :show
        resource :diagnostics, only: :show
        resource :agentic_shopping, only: :show, controller: 'agentic_shopping'
        resource :storefront, only: [:show, :update], controller: 'storefront' do
          post :check
          post :renew_key
        end

        # Store Settings
        resource :store, only: [:show, :update], controller: 'store' do
          get :data_sources
        end
        # The store's own custom fields and translations, addressed by its id like every other
        # parent. The controller only ever resolves the current store.
        resources :stores, only: [], concerns: [:custom_fieldable, :translatable]

        # Staff & access (invitations, admin users, roles, API keys)
        resources :admin_users, only: [:index, :show, :update, :destroy]
        resources :invitations, only: [:index, :show, :create, :destroy] do
          patch :resend, on: :member
          resource :acceptance_link, only: [:show], controller: 'invitations/acceptance_links'
        end
        resources :api_keys, only: [:index, :show, :create, :update, :destroy] do
          get :current, on: :collection
          patch :revoke, on: :member
        end
        resources :allowed_origins
        resources :data_feeds do
          get :types, on: :collection
          post :regenerate, on: :member
        end
        resources :webhook_events, only: [:index]
        resources :webhook_endpoints do
          member do
            post :send_test
            patch :enable
            patch :disable
          end
          resources :deliveries, controller: 'webhook_deliveries', only: [:index, :show] do
            post :redeliver, on: :member
          end
        end
        # Addressed by template key with dots (`spree.order_mailer.confirm_email`).
        resources :email_templates, only: [:index, :show, :destroy], format: false,
                                    constraints: { id: /[a-z0-9_.]+/, email_template_id: /[a-z0-9_.]+/ } do
          scope module: :email_templates do
            resource :draft, only: [:update, :destroy]
            resource :publication, only: [:create]
            resource :preview, only: [:create]
            resource :test_email, only: [:create]
            resources :sample_records, only: [:index]
            resources :revisions, only: [:index], constraints: { id: %r{[^/]+} } do
              resource :restoration, only: [:create]
            end
          end
        end
        resources :roles, only: [:index, :show, :create, :update, :destroy]
        resources :permissions, only: [:index]

        # File uploads — see docs/plans/6.0-uploads-and-file-ownership.md
        resources :files, only: [:create]

        # CSV Exports — see docs/plans/5.5-admin-spa-csv-export.md
        resources :exports, only: [:index, :show, :create, :destroy] do
          get :download, on: :member
        end

        # CSV Imports — see docs/plans/5.6-admin-spa-csv-import.md
        resources :imports, only: [:index, :show, :create, :destroy] do
          collection do
            get :template
            get :example
          end
          member do
            patch :complete_mapping
            patch :retry_failed_rows
            get :download
          end
          resources :rows, only: [:index], controller: 'import_rows'
        end

        # Products
        resources :product_types, concerns: :custom_fieldable do
          post :apply_to_products, on: :member
        end
        resources :products, concerns: [:custom_fieldable, :translatable] do
          member do
            post :clone
            # Closing a review a seller opened
            # (docs/plans/6.0-seller-product-submission.md).
            patch :approve
            patch :reject
            # One product's status, through the workflow that publishes its
            # event; bulk_status_update writes the column for many at once.
            patch :activate
            patch :archive
            patch :draft
          end
          collection do
            post :bulk_status_update
            post :bulk_add_to_categories
            post :bulk_remove_from_categories
            post :bulk_add_to_collections
            post :bulk_remove_from_collections
            post :bulk_add_to_channels
            post :bulk_remove_from_channels
            post :bulk_add_tags
            post :bulk_remove_tags
            delete :bulk_destroy
          end
          resources :variants, controller: 'products/variants' do
            resources :media, controller: 'media', only: [:index, :create, :update, :destroy]
          end
          # Per-channel publishing, with an optional window.
          resources :publications, controller: 'products/publications', only: [:index, :create, :update, :destroy]
          resources :media, controller: 'media', only: [:index, :create, :update, :destroy]
          resources :digital_assets, controller: 'products/digital_assets',
                                     only: [:index, :create, :show, :update, :destroy] do
            get :providers, on: :collection
          end
        end

        # Digital download grants — read and reset only; they are created by
        # order completion, never by hand.
        resources :digital_links, only: [:index, :show] do
          patch :reset, on: :member
        end

        # Media library — every file in the store, placed or not. Files are put
        # ON a product through the nested media routes above; this is where they
        # are uploaded, browsed and deleted.
        resources :media, controller: 'media_library', only: [:index, :show, :create, :update, :destroy], concerns: :custom_fieldable do
          get :usage, on: :member
        end

        # Categories
        resources :categories, concerns: [:custom_fieldable, :translatable] do
          patch :reposition, on: :member

          # Manual product membership + ordering within the category.
          concerns :product_membership, controller: 'categories/products', positioned: true
          # Per-channel publishing, with an optional window. Unpublishing a category hides its subcategories too.
          resources :publications, controller: 'categories/publications', only: [:index, :create, :update, :destroy]
        end

        # Collections (flat, merchandising). Reordering the collection itself is a
        # plain `position` update (acts_as_list reorders on save), so there is no
        # top-level reposition action — only the nested membership has one.
        resources :collections, concerns: [:custom_fieldable, :translatable] do
          # Manual product membership + ordering within the collection.
          concerns :product_membership, controller: 'collections/products', positioned: true
          # Per-channel publishing, with an optional window.
          resources :publications, controller: 'collections/publications', only: [:index, :create, :update, :destroy]
          # Products kept out whatever the rules match or a merchant picked.
          resources :exclusions, controller: 'collections/exclusions', only: [:index, :create, :destroy]
        end

        # Subclass discovery for the collection rules editor, mirroring
        # `/promotion_rules/types`. Top-level (and read-only) because rules are
        # written through the collection's own `rules` setter, not nested CRUD.
        get 'collection_rules/types', to: 'collection_rules#types'

        # Option Types (with nested option_values in payload)
        resources :option_types, concerns: [:custom_fieldable, :translatable] do
          # Adds one value without replacing the list, which may have grown since it was loaded.
          resources :option_values, only: [:create], controller: 'option_types/option_values'
        end
        # Option values are written inside their option type; only their
        # custom fields have a route of their own.
        resources :option_values, only: [], concerns: :custom_fieldable

        # Store policies (terms of service, privacy, returns, shipping, …)
        resources :policies, concerns: [:translatable]

        # Tax Categories
        resources :tax_categories

        # Tax Rates — the internal tax provider's configuration
        resources :tax_rates, concerns: :custom_fieldable

        # Selectable tax engines and their declared limits (discovery only)
        resources :tax_providers, only: [:index] do
          member { get :tax_codes }
        end
        # How sellers get paid. Discovery only — the choice itself is a store
        # preference, so there is nothing here to create.
        resources :payout_providers, only: [:index]

        # Return / claim / refund / cancellation / tax exemption reasons (dropdowns + settings management)
        resources :return_reasons
        resources :claim_reasons
        resources :refund_reasons
        resources :order_cancellation_reasons
        resources :tax_exemption_reasons

        # Markets
        resources :markets
        # The companies the store sells as, printed on its invoices.
        resources :business_entities

        # Inventory
        resources :stock_locations
        resources :stock_reservations, only: [:index, :show]
        resources :stock_levels, only: [:index, :show, :update, :destroy] do
          post :bulk_upsert, on: :collection
        end
        resources :stock_movements, only: [:index, :show]
        resources :stock_transfers, concerns: :custom_fieldable do
          member do
            patch :mark_ready
            patch :mark_in_transit
            patch :mark_draft
            patch :close
            patch :cancel
          end
          resources :stock_receipts, only: [:index, :show, :create], module: :stock_transfers
        end

        # Purchasing
        resources :suppliers, concerns: :custom_fieldable
        resources :purchase_orders, concerns: :custom_fieldable do
          member do
            patch :mark_ordered
            patch :mark_draft
            patch :close
            patch :cancel
          end
          resources :stock_receipts, only: [:index, :show, :create], module: :purchase_orders
        end

        # Payment Methods
        resources :delivery_methods, concerns: :custom_fieldable do
          collection do
            get :calculators
            get :fulfillment_providers
            get :rate_providers
          end
          resources :rules, controller: 'delivery_methods/rules', only: [:index, :show, :create, :update, :destroy]
        end
        resources :tracking_carriers, only: [:index]
        resources :delivery_method_rules, only: [] do
          get :types, on: :collection
        end
        resources :delivery_zones
        resources :package_types

        resources :delivery_profiles do
          get :kinds, on: :collection
          resources :origin_groups, controller: 'delivery_profiles/origin_groups',
                                    only: [:index, :show, :create, :update, :destroy]
        end

        resources :payment_methods, concerns: :custom_fieldable do
          get :types, on: :collection
          post :test_agent_payment, on: :member
          resources :rules, controller: 'payment_methods/rules', only: [:index, :show, :create, :update, :destroy]
        end
        get 'payment_method_rules/types', to: 'payment_methods/rules#types'

        resources :integrations do
          get :types, on: :collection
          post :test, on: :member
          resources :logs, controller: 'integrations/logs', only: [:index, :show]
        end

        # Maintenance tasks — see docs/plans/6.0-maintenance-tasks.md.
        # A run names its task by the short name the upgrade steps give.
        resources :upgrade_steps, only: [:index]
        resources :maintenance_task_runs, only: [:index, :show, :create] do
          scope module: :maintenance_task_runs do
            resource :cancellation, only: [:create]
          end
        end

        # Promotions, with nested actions/rules/coupon codes.
        resources :promotions, concerns: :custom_fieldable do
          resources :promotion_actions, only: [:index, :show, :create, :update, :destroy]
          resources :promotion_rules, only: [:index, :show, :create, :update, :destroy]
          resources :coupon_codes, only: [:index, :show]
        end

        # Subclass discovery for the promotion editor: `/promotion_actions/types`
        # and `/promotion_rules/types` enumerate registered subclasses with
        # their preference schemas. Top-level so the SPA can build the
        # "Add action / Add rule" pickers without a parent promotion.
        get 'promotion_actions/types', to: 'promotion_actions#types'
        get 'promotion_rules/types',   to: 'promotion_rules#types'

        # Calculator catalog for actions that include CalculatedAdjustments
        # (CreateAdjustment, CreateItemAdjustments). Returns the registered
        # calculator subclasses for the given action type along with each
        # calculator's preference schema, so the SPA can render the picker
        # + nested calculator preferences.
        get 'promotion_actions/calculators', to: 'promotion_actions#calculators'

        # Tags (autocomplete for product/order/user tag inputs)
        resources :tags, only: [:index]

        # Customers
        resources :customers, concerns: :custom_fieldable do
          resources :addresses, controller: 'customers/addresses'
          resources :credit_cards, controller: 'customers/credit_cards', only: [:index, :show, :destroy]
          resources :payment_sources, controller: 'customers/payment_sources', only: [:index, :show, :destroy]
          resources :store_credits, controller: 'customers/store_credits'
          resources :activities, controller: 'customers/activities', only: [:index, :create, :update, :destroy]
          resources :tax_identifiers, controller: 'customers/tax_identifiers' do
            post :validate, on: :member
          end

          member do
            # GDPR: answer a subject access request, or carry out an erasure.
            # Both are how these requests actually arrive — by email to the
            # merchant, from people who often can no longer sign in.
            get :export
            post :anonymize
          end

          collection do
            post :bulk_add_to_groups
            post :bulk_remove_from_groups
            post :bulk_add_tags
            post :bulk_remove_tags
          end
        end

        # GDPR compliance log. Requests are records of what happened, so they
        # are created and read but never edited or deleted — an editable audit
        # trail is not one.
        resources :data_requests, only: [:index, :show, :create]
        resources :consent_records, only: [:index, :show]

        # Customer groups (segmentation; used by promotion rules + bulk customer ops)
        resources :customer_groups

        # Marketplace sellers. Each status change is its own member action
        # because each one is a workflow with its own arguments — mass
        # assignment would skip the mail and the extension hooks.
        resources :sellers, concerns: :custom_fieldable do
          member do
            post :invite
            patch :approve
            patch :suspend
            patch :reject
            # Where the seller stands against the marketplace's checklist,
            # and the way back to onboarding when something has to be redone.
            get :onboarding
            patch :reopen_onboarding
          end

          # Where the seller stands on the ledger, one row per currency.
          resources :balances, only: [:index], controller: 'sellers/balances'

          # Settling this seller by hand. The scheduled sweep skips anyone on
          # the `manual` interval — this is where the operator decides.
          resources :payouts, only: [:create], controller: 'sellers/payouts'

          # Who runs this seller, and the offers nobody has accepted yet.
          # The operator is the only one who can repair a seller whose team
          # has locked itself out, which the seller's own panel cannot do.
          resources :team, only: [:index, :destroy], controller: 'sellers/team'
          resources :invitations, only: [:index, :create, :destroy], controller: 'sellers/invitations' do
            patch :resend, on: :member
            resource :acceptance_link, only: [:show], controller: 'sellers/invitations/acceptance_links'
          end

          # What this seller submitted about the requirements, and the
          # operator's decisions on it. Nested, because a submission means
          # nothing outside the seller it belongs to.
          resources :requirement_submissions, only: [:index, :show, :create],
                                              controller: 'seller_requirement_submissions' do
            member do
              patch :accept
              patch :reject
              get :download
            end
          end
        end

        # What this marketplace asks of a seller before it will let them
        # trade. Configuration, so it hangs off the store rather than a
        # seller.
        resources :seller_requirements do
          get :types, on: :collection
        end

        # Commissions — what the marketplace charges its sellers. Rates are
        # configuration; lines are the record of what was charged, so they are
        # read-only.
        resources :commission_rates do
          get :rule_types, on: :collection
        end
        resources :commission_lines, only: [:index, :show]

        # The fund ledger — what sellers earned, and what has been sent them.
        # Both are written by fulfilment and by the sweep rather than by a
        # caller, so both are read-only. The one thing an operator does is say
        # a settlement landed, which the built-in provider depends on: it
        # records what to send and waits to be told it went.
        resources :seller_transfers, only: [:index, :show]
        resources :seller_payouts, only: [:index, :show] do
          patch :complete, on: :member
          # Commission invoices the marketplace issued the seller.
          resources :invoices, controller: 'seller_payouts/invoices', only: [:index, :create]
        end

        # What one checkout produced when it reached several sellers. Read-only:
        # everything an operator acts on lives on the orders inside it.
        resources :order_groups, only: [:index, :show]

        # Business customers — a tree of company nodes. Nested collections are
        # listed and created under their node and then addressed directly, so
        # a caller holding an entry id does not have to know its company.
        resources :companies, concerns: :custom_fieldable do
          member do
            patch :approve
            patch :deny
            patch :suspend
            patch :close
          end

          # The node's address book.
          resources :addresses, controller: 'companies/addresses'

          # The people with standing over the node. Creation takes an email:
          # a membership for an existing customer, an invitation otherwise.
          resources :memberships, controller: 'companies/memberships',
                                  only: [:index, :show, :create, :update, :destroy]
          # The node's member roles, read only.
          resources :roles, controller: 'companies/roles', only: [:index]
          # DELETE revokes the invitation rather than erasing the record.
          resources :invitations, controller: 'companies/invitations',
                                  only: [:index, :show, :destroy]

          # The business's own registration — the number on its invoices, which
          # outranks the buyer's own. Same shape as the customer's.
          resources :tax_identifiers, controller: 'companies/tax_identifiers' do
            post :validate, on: :member
          end

          # Exemption evidence. Accepting or withdrawing one is its own action —
          # never mass assignment — and a verified certificate is revoked
          # rather than deleted.
          resources :tax_exemption_certificates, controller: 'companies/tax_exemption_certificates' do
            member do
              patch :verify
              patch :revoke
              get :download
            end
          end
        end


        # Catalogs — assortment + optional price list, assigned to a buyer
        # audience (customer group, or company subtree).
        resources :catalogs do
          member do
            post :assign
            post :import_products
            # Going live is its own act, not a column write: an agreement is
            # checked before it starts reaching buyers, and what has to happen
            # alongside hangs off the workflow's hooks.
            patch :activate
            patch :deactivate
          end
          # Assortment membership. Unordered: a catalog decides what a buyer
          # sees, never the order they see it in.
          concerns :product_membership, controller: 'catalogs/products'

          # Commercial terms. Typed per grain rather than one rules endpoint:
          # quantity rules are per variant, minimums are per currency.
          #
          # Quantity rules are written as a whole set, because the agreement
          # editor stages every term behind the catalog's Save: a half-applied
          # agreement is not a state to leave a merchant in. They are read
          # back on the assortment rows themselves (`expand=quantity_rule` on
          # this catalog's products), where the variants they roll up are
          # already loaded (docs/plans/6.0-volume-pricing.md).
          resources :quantity_rules, controller: 'catalogs/quantity_rules', only: [] do
            collection { put :upsert, path: '' }
          end
          resources :order_minimums, controller: 'catalogs/order_minimums',
                                     only: [:index, :show, :create, :update, :destroy]
        end
        resources :catalog_assignments, only: [:show, :destroy]

        # Price lists
        resources :price_lists do
          get :price_rule_types, on: :collection
          member do
            patch :activate
            patch :deactivate
          end
          # Which products the list prices. Adding materializes placeholder
          # prices per variant x currency; removing hard-deletes the rows.
          concerns :product_membership, controller: 'price_lists/products'
        end

        # Prices (generic — covers base prices AND price-list overrides).
        resources :prices do
          collection do
            post :bulk_upsert
            delete :bulk_destroy
          end
        end

        # Gift cards
        resources :gift_cards, concerns: :custom_fieldable
        resources :gift_card_batches, only: [:index, :show, :create]

        # Store credits across all customers. Read-only: issuing, editing and
        # deleting a credit stays nested under the customer that holds it.
        resources :store_credits, only: [:index, :show], concerns: :custom_fieldable do
          resources :events, only: [:index], controller: 'store_credits/events'
        end

        # Post-sale, across all orders. Read-only — creating any of these
        # needs an order, so writes live under /orders/:order_id/...
        resources :returns, only: [:index, :show], concerns: :custom_fieldable
        resources :exchanges, only: [:index, :show], concerns: :custom_fieldable
        resources :claims, only: [:index, :show], concerns: :custom_fieldable
        # A fulfillment is read and written under its order. Its custom fields
        # are addressed by its own id, like every other record's.
        resources :fulfillments, only: [], concerns: :custom_fieldable
        # Every invoice in the store, for accountants. Created under the order
        # or seller payout it belongs to.
        resources :invoices, only: [:index, :show, :update, :destroy] do
          member do
            get :download
            post :resend
          end
        end
        # Open carts, active and abandoned, read-only. Carts are written
        # through the Store API; a completed one is read through its order.
        resources :carts, only: [:index, :show]

        # Channels (per-store distribution surfaces)
        resources :channels do
          member do
            post :add_products
            post :remove_products
            post :add_categories
            post :remove_categories
            post :add_collections
            post :remove_collections
          end

          resources :order_routing_rules, only: [:index, :show, :create, :update, :destroy]
        end

        # Subclass discovery for the routing-rules editor, mirroring
        # `/promotion_rules/types`. Top-level so the SPA can build the
        # "Add rule" picker without a parent channel.
        get 'order_routing_rules/types', to: 'order_routing_rules#types'

        # Variants (top-level, for search/autocomplete across all products)
        resources :variants, only: [:index, :show], concerns: :custom_fieldable

        # Countries (with ?expand=states for state/province dropdown)
        resources :countries, only: [:index, :show]

        # Orders
        resources :orders, concerns: :custom_fieldable do
          member do
            patch :complete
            patch :cancel
            patch :approve
            post :resend_confirmation
            post :resend_digital_links
            # The buyer's purchase order, streamed through the API so it is
            # never reachable without admin credentials.
            get :po_document
          end

          resources :items, only: [:index, :show, :create, :update, :destroy], controller: 'orders/items'
          resources :fulfillments, controller: 'orders/fulfillments', only: [:index, :show, :create, :update] do
            member do
              patch :fulfill
              patch :mark_delivered
              patch :cancel
              patch :split
            end

            resources :labels, controller: 'orders/labels', only: [:index, :show, :create, :destroy] do
              member do
                get :download
                patch :refund
              end
            end
            resources :deliveries, controller: 'orders/deliveries', only: [:index, :show, :create, :update, :destroy] do
              patch :mark_delivered, on: :member
            end
          end
          resources :returns, controller: 'orders/returns', only: [:index, :show, :create, :update] do
            member do
              patch :approve
              patch :receive
              patch :refund
              patch :cancel
            end

            resources :labels, controller: 'orders/labels', only: [:index, :show, :create, :destroy] do
              member do
                get :download
                patch :refund
              end
            end
          end
          resources :exchanges, controller: 'orders/exchanges', only: [:index, :show, :create, :update] do
            member do
              patch :approve
              patch :receive
              patch :fulfill
              patch :cancel
            end
          end
          resources :claims, controller: 'orders/claims', only: [:index, :show, :create, :update] do
            member do
              patch :approve
              patch :resolve
              patch :deny
              patch :cancel
            end
          end
          resources :payments, controller: 'orders/payments', only: [:index, :show, :create] do
            member do
              patch :capture
              patch :void
              patch :authorize
            end
          end
          resources :refunds, controller: 'orders/refunds', only: [:index, :create]
          resources :tax_lines, controller: 'orders/tax_lines', only: [:index, :show]
          # Read-only — the registration frozen onto the order at completion.
          resource :tax_identifier, controller: 'orders/tax_identifiers', only: [:show]
          resources :discounts, controller: 'orders/discounts', only: [:index, :show, :create, :update, :destroy]
          resources :discount_codes, controller: 'orders/discount_codes', only: [:create, :destroy]
          resources :fees, controller: 'orders/fees', only: [:index, :show, :create, :update, :destroy]
          resources :gift_cards, controller: 'orders/gift_cards', only: [:create, :destroy]
          resources :order_changes, controller: 'orders/order_changes', only: [:index, :show, :create] do
            post :preview, on: :collection
            member do
              patch :confirm
              patch :cancel
            end
          end
          resource :store_credits, controller: 'orders/store_credits', only: [:create, :destroy]
          resources :invoices, controller: 'orders/invoices', only: [:index, :create] do
            post :generate, on: :collection
          end
          resources :invoice_requests, controller: 'orders/invoice_requests', only: [:index]
          resources :documents, controller: 'orders/documents', only: [:index, :show, :create, :update, :destroy] do
            get :download, on: :member
          end
          resources :activities, controller: 'orders/activities', only: [:index, :create, :update, :destroy]
        end
      end

      # The marketplace seller panel. A branch of its own rather than a
      # narrowing of :admin — every endpoint here scope-fetches through
      # current_seller, which is what makes cross-seller access impossible by
      # construction rather than by rule.
      namespace :seller do
        # Everything unauthenticated lives under auth/, so the refresh
        # cookie's path covers it and nothing else.
        post 'auth/login', to: 'auth#create'
        post 'auth/refresh', to: 'auth#refresh'
        post 'auth/logout', to: 'auth#logout'
        get 'auth/providers', to: 'auth#providers'

        # Public invitation acceptance — unauthenticated; the prefixed ID +
        # token in the emailed link are the credential.
        get 'auth/invitations/:id/lookup', to: 'invitation_acceptances#lookup'
        post 'auth/invitations/:id/accept', to: 'invitation_acceptances#accept'

        # Public password reset — unauthenticated; the emailed token is the
        # credential. Under `auth/` so the refresh cookie issued on success
        # shares its path with `/auth/refresh`.
        post 'auth/password_resets', to: 'password_resets#create'
        patch 'auth/password_resets/:id', to: 'password_resets#update'

        get 'me', to: 'me#show'
        # Self-service edits to the signed-in person's own account — their
        # name, photo and panel language. Distinct from `profile`, which is
        # the seller business they act for.
        patch 'me', to: 'me#update'

        # Singular: the seller in play is always `current_seller`.
        resource :profile, only: [:show, :update], controller: 'profile'

        # The seller's own registrations — a collection, like a company's: a
        # business trading in several regimes holds one in each.
        resources :tax_identifiers, only: [:index, :create, :update, :destroy],
                                    controller: 'tax_identifiers' do
          post :validate, on: :member
        end

        resources :team, only: [:index, :create, :destroy], controller: 'team'

        # Creating an invitation is hiring, so it lives on `team`; chasing or
        # withdrawing one is bookkeeping on the offer.
        resources :invitations, only: [:index, :destroy], controller: 'invitations' do
          patch :resend, on: :member
          resource :acceptance_link, only: [:show], controller: 'invitations/acceptance_links'
        end

        resources :products, only: [:index, :show, :create, :update, :destroy] do
          # Status moves are actions, not an attribute: putting a product on
          # sale is the marketplace's call, so a seller asks rather than sets.
          member do
            patch :submit
            patch :draft
            patch :archive
          end

          # The same three moves over a selection. Only the ones a seller may
          # make alone: there is no bulk route onto `active`, because reaching
          # it is the operator's decision on one listing at a time.
          collection do
            post :bulk_submit
            post :bulk_status_update
            delete :bulk_destroy
          end

          resources :digital_assets, controller: 'products/digital_assets',
                                     only: [:index, :create, :show, :update, :destroy]
          resources :media, controller: 'products/media', only: [:destroy]
        end


        # What this seller has sold. Cancelling is a member action because it
        # is a workflow with its own arguments, and fulfilling is nested: a
        # parcel means nothing outside the order it belongs to.
        #
        # No `update`: an order is created by a shopper checking out and its
        # terms are the marketplace's, so the branch routes no general write.
        # Correcting a delivery address is the one exception a merchant of
        # record needs, and it is its own named action rather than a PATCH
        # that would accept whatever the order serializer happens to permit.
        resources :orders, only: [:index, :show] do
          member do
            patch :cancel
            patch :address
          end

          # Singular: an order has one set of notes, so they are a resource to
          # read and update rather than a verb on the order.
          resource :notes, only: [:show, :update], controller: 'orders/notes'

          # Invoices are created here and read across orders at /invoices.
          resources :invoices, controller: 'orders/invoices', only: [:index, :create]
          resources :invoice_requests, controller: 'orders/invoice_requests', only: [:index]
          resources :documents, controller: 'orders/documents', only: [:index, :show, :create, :update, :destroy] do
            get :download, on: :member
          end

          # No `mark_delivered`: that a parcel arrived is the buyer's word,
          # not the sender's, so confirming receipt stays with the operator
          # and the carrier feed.
          resources :fulfillments, only: [:index, :show, :update], controller: 'orders/fulfillments' do
            member do
              patch :fulfill
              patch :cancel
              patch :split
            end

            # A parcel's consignments and its postage. Both hang off the
            # fulfillment because that is what actually travels.
            resources :deliveries, controller: 'orders/deliveries', only: [:index, :show, :create, :update, :destroy]
            resources :labels, controller: 'orders/labels', only: [:index, :show, :create, :destroy] do
              get :download, on: :member
            end
          end

          # Putting a sale right. The seller is merchant of record for their
          # own child order, so taking the goods back and giving the money
          # back are theirs (docs/plans/6.0-seller-order-management.md).
          # Every status move is its own action, because each carries
          # arguments of its own — receiving records what actually arrived,
          # refunding names a method and an amount.
          resources :returns, only: [:index, :show, :create], controller: 'orders/returns' do
            member do
              patch :approve
              patch :receive
              patch :refund
              patch :cancel
            end
          end

          resources :exchanges, only: [:index, :show, :create], controller: 'orders/exchanges' do
            member do
              patch :approve
              patch :receive
              patch :fulfill
              patch :cancel
            end
          end

          resources :claims, only: [:index, :show, :create], controller: 'orders/claims' do
            member do
              patch :approve
              patch :resolve
              patch :deny
              patch :cancel
            end
          end
        end

        # What is open across every order. Read-only: each record is acted on
        # from the order it belongs to.
        resources :returns, only: [:index]
        resources :exchanges, only: [:index]
        resources :claims, only: [:index]

        # The marketplace's own vocabularies. Read-only: a seller picks a
        # reason, the operator decides what the reasons are.
        resources :return_reasons, only: [:index]
        resources :claim_reasons, only: [:index]
        resources :markets, only: [:index]
        resources :order_cancellation_reasons, only: [:index]

        # Registry data — which carriers a tracking number can be pinned to.
        resources :tracking_carriers, only: [:index]

        resources :files, only: [:create]

        # CSV of what this seller sold, or of their catalogue. Created, polled
        # and downloaded — no index, since a seller has no history page to
        # list, and no destroy, since retention is the marketplace's business.
        resources :exports, only: [:create, :show] do
          get :download, on: :member
        end

        # Bulk-listing a catalog by CSV. The operator's pipeline, narrowed to
        # this seller: rows may only resolve onto their own products, and the
        # products they create are theirs and land as drafts for review
        # (docs/plans/5.6-admin-spa-csv-import.md).
        resources :imports, only: [:index, :show, :create, :destroy] do
          collection do
            get :template
            get :example
          end
          member do
            patch :complete_mapping
            patch :retry_failed_rows
            get :download
          end
          resources :rows, only: [:index], controller: 'import_rows'
        end

        # The types a seller may list against. Read only — defining a type is
        # the operator's (docs/plans/6.0-seller-product-submission.md).
        resources :product_types, only: [:index, :show]

        # The option types and values a seller builds variants from. A seller
        # may add to them when the store allows it, never change them
        # (docs/plans/6.2-seller-permissions.md).
        resources :option_types, only: [:index, :show, :create] do
          resources :option_values, only: [:create], controller: 'option_types/option_values'
        end

        # The marketplace's delivery vocabulary, for the product form's picker.
        # Read only: a seller assigns a profile, never creates one
        # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
        resources :delivery_profiles, only: [:index]

        # The marketplace's zones, for the destination picker on a seller's
        # own method. Read only for the same reason profiles are: where the
        # marketplace ships is its own decision
        # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
        resources :delivery_zones, only: [:index]

        # How this seller ships. The listing carries the marketplace methods
        # shared with sellers alongside the seller's own; only the seller's
        # own can be written.
        resources :delivery_methods do
          collection do
            get :calculators
            get :rule_types
          end
        end

        # What this seller packs into. The listing carries the marketplace's
        # own packaging alongside the seller's; only the seller's own can be
        # written (docs/plans/6.0-seller-package-types.md).
        resources :package_types

        # No destroy: a location holds stock levels and is named on historical
        # fulfillments, so a seller retires one by deactivating it.
        resources :stock_locations, only: [:index, :show, :create, :update]

        resources :countries, only: [:index]

        # The seller's own policy documents.
        resources :policies

        # The seller's own books, read-only: where they stand, what each
        # order earned them, and what has been sent. Written by fulfilment
        # and the sweep, never by the seller.
        namespace :dashboard do
          resource :sales, only: [:show]
          resources :counters, only: [:index]
        end

        resources :balances, only: [:index]
        resources :transfers, only: [:index, :show]
        resources :payouts, only: [:index, :show]
        # Invoices on the seller's orders, and the commission invoices the
        # marketplace issued them.
        resources :invoices, only: [:index, :show, :destroy] do
          member do
            get :download
            post :resend
          end
        end

        # Singular: the checklist is always `current_seller`'s.
        resource :onboarding, only: [:show], controller: 'onboarding' do
          post :submit_for_review
          # A fresh link to the payout provider's own onboarding. A POST
          # because asking for one creates the account at the provider if the
          # seller has none.
          post :payout_account
        end

        resources :requirements, only: [] do
          resources :submissions, only: [:create], controller: 'requirement_submissions'
        end
        resources :requirement_submissions, only: [] do
          get :download, on: :member
        end
      end

      # RFC 9728 Protected Resource Metadata. One document per protected
      # resource, named by the surface that registered it, so a client
      # discovers which authorization server guards the URL it was given.
      # Unauthenticated: a client has no credential at the point it asks.
      get 'oauth/protected-resource/:resource_key',
          to: 'oauth/metadata#show',
          as: :oauth_protected_resource

      # RFC 8414 metadata of the store's own authorization server, read by its
      # storefront with a publishable key.
      get 'oauth/authorization-server/store', to: 'oauth/metadata#authorization_server'

      # Webhooks (outside of store namespace — no API key authentication)
      namespace :webhooks do
        post 'payments/:payment_method_id', to: 'payments#create', as: :payment_webhook
        post 'fulfillments/:integration_id', to: 'fulfillments#create', as: :fulfillment_webhook
        # Marketplace events about sellers rather than about a payment —
        # whether a seller may be paid, and whether a payout reached their
        # bank. A separate endpoint because providers scope these separately:
        # events originating in a seller's own account arrive on a different
        # subscription, with a different signing secret, than the
        # marketplace's own payment events.
        post 'payouts/:payment_method_id', to: 'payouts#create', as: :payout_webhook
      end
    end
  end

  # The authorization server's own endpoints: /oauth/authorize, /oauth/token,
  # /oauth/revoke and RFC 8414 metadata. Outside the versioned API namespace —
  # the OAuth protocol is not a Spree API resource and its paths are fixed by
  # the spec and by what clients expect to find.
  #
  # `authorizations` is NOT skipped. Skipping it would leave the metadata
  # document without an `authorization_endpoint`, which is required for the
  # code flow, so a consumer client would have nowhere to send the browser.
  # The controller is Spree's own and redirects to the dashboard's consent
  # screen instead of rendering Doorkeeper's HTML.
  #
  # The application-management controllers stay skipped: connected apps are
  # managed through /api/v3/admin/oauth/applications, under the Admin API's
  # own authentication.
  # `controllers` is a block method, not an option to `use_doorkeeper`.
  #
  # Doorkeeper's own controllers need a leading slash because these routes are
  # drawn inside Spree::Core::Engine, which isolates the namespace — a bare
  # `doorkeeper/tokens` resolves as `Spree::Doorkeeper::Tokens` and fails on
  # the first request. Spree's own authorizations controller is named from the
  # application root WITHOUT a slash, because the metadata document builds its
  # URL with `url_for(controller: "/#{name}")` and adds the slash itself.
  use_doorkeeper scope: 'oauth' do
    controllers authorizations: 'api/v3/oauth/authorizations',
                tokens: 'api/v3/oauth/tokens',
                token_info: 'api/v3/oauth/token_info',
                metadata: '/spree/api/v3/oauth/server_metadata'
    skip_controllers :applications, :authorized_applications
  end
end
