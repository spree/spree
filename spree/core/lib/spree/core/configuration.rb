# This is the primary location for defining Spree Core preferences
#
# The expectation is that this is created once and stored in
# the spree environment
#
# setters:
# a.color = :blue
# a[:color] = :blue
# a.set :color = :blue
# a.preferred_color = :blue
#
# getters:
# a.color
# a[:color]
# a.get :color
# a.preferred_color
#
require 'spree/core/preferences/configuration' # for compatibility reasons
require 'spree/core/preferences/runtime_configuration'
require 'spree/core/preferences/preferable'

module Spree
  module Core
    class Configuration < Preferences::RuntimeConfiguration
      # Alphabetized to more easily lookup particular preferences
      preference :address_requires_phone, :boolean, default: false, deprecated: 'Use the address_requires_phone preference in the Spree::Store model'
      preference :admin_url, :string, default: nil, deprecated: 'Use dashboard_url (or the SPREE_DASHBOARD_URL environment variable) instead — both name the origin where the dashboard is hosted.'
      # Origin where the React dashboard is hosted (e.g. `https://dashboard.shop.com`),
      # used for every link that sends someone into the dashboard: invitation
      # emails, the SSO callback, and the first-run setup link. Set
      # SPREE_DASHBOARD_URL in the environment rather than editing an
      # initializer — the setup link is printed by `db:seed`, before there is
      # any way to configure a running app.
      preference :dashboard_url, :string, default: nil, env: 'SPREE_DASHBOARD_URL'
      # Origin where the seller panel is hosted (e.g. `https://sellers.shop.com`).
      # Separate from `dashboard_url` because the two are different apps for
      # different audiences: a seller invitation sent to the staff dashboard
      # lands on a page that authenticates against the Admin API, which no
      # seller may call. Unset on a marketplace that runs no panel, in which
      # case seller invitations fall back to the dashboard origin.
      preference :seller_panel_url, :string, default: nil, env: 'SPREE_SELLER_PANEL_URL'
      preference :allow_checkout_on_gateway_error, :boolean, default: false, deprecated: 'Nothing reads this in Spree 6 — completion checks whether payments cover the total, so a failed gateway call never completes an order'
      preference :allow_empty_price_amount, :boolean, default: false, env: 'SPREE_ALLOW_EMPTY_PRICE_AMOUNT'
      preference :alternative_shipping_phone, :boolean, default: false, deprecated: 'Nothing reads this in Spree 6'
      preference :always_include_confirm_step, :boolean, default: false, deprecated: 'Use the always_include_confirm_step preference in the Spree::Store model'
      preference :always_use_translations, :boolean, default: false, env: 'SPREE_ALWAYS_USE_TRANSLATIONS'
      preference :auto_capture, :boolean, default: true, deprecated: 'Set it on the store instead' # automatically capture the credit card (as opposed to just authorize and capture later)
      preference :auto_capture_on_dispatch, :boolean, default: false, deprecated: 'Set it on the store instead' # Captures payment on dispatch rather than at checkout.
      preference :company, :boolean, default: false, deprecated: 'Use the company_field_enabled preference in the Spree::Store model' # Request company field for billing and shipping addr
      preference :credit_to_new_allocation, :boolean, default: false, env: 'SPREE_CREDIT_TO_NEW_ALLOCATION'
      preference :disable_migration_check, :boolean, default: false, env: 'SPREE_DISABLE_MIGRATION_CHECK' # when turned on disables the startup warning about missing engine migrations
      preference :disable_sku_validation, :boolean, default: false, deprecated: 'Set it on the store instead' # when turned on disables the built-in SKU uniqueness validation
      preference :disable_store_presence_validation, :boolean, default: false, deprecated: true # when turned off disables Store presence validation for Products and Payment Methods
      preference :events_log_enabled, :boolean, default: true, env: 'SPREE_EVENTS_LOG_ENABLED' # Log all Spree events to Rails logger
      preference :expedited_exchanges, :boolean, default: false, deprecated: 'Exchanges are their own record in Spree 6 — see Spree::Exchange and the Exchanges::Fulfill workflow'
      preference :expedited_exchanges_days_window, :integer, default: 14, deprecated: 'Exchanges are their own record in Spree 6 — see Spree::Exchange and the Exchanges::Fulfill workflow'
      preference :geocode_addresses, :boolean, default: true, env: 'SPREE_GEOCODE_ADDRESSES'
      preference :images_save_from_url_job_attempts, :integer, default: 5, env: 'SPREE_IMAGES_SAVE_FROM_URL_JOB_ATTEMPTS'
      preference :max_image_download_size, :integer, default: 20_971_520, env: 'SPREE_MAX_IMAGE_DOWNLOAD_SIZE' # 20 MB in bytes

      # Preprocessed product image variant sizes at 2x retina resolution.
      # These variants are generated on upload to reduce runtime processing.
      # Pass the variant to spree_image_url instead of a width and height.
      #
      # Default sizes:
      #   mini (128x128)     - admin thumbnails, checkout line items
      #   small (256x256)    - cart/order items, gallery thumbnails
      #   medium (400x400)   - mobile listing, admin media
      #   large (720x720)    - product listing, mobile gallery
      #   xlarge (2000x2000) - gallery main, lightbox
      #
      # To customize, override in your initializer:
      #   Spree::Config.product_image_variant_sizes = {
      #     mini: [128, 128],
      #     small: [256, 256],
      #     # ... your custom sizes
      #   }
      attr_writer :product_image_variant_sizes

      def product_image_variant_sizes
        @product_image_variant_sizes ||= {
          mini: [128, 128],
          small: [256, 256],
          medium: [400, 400],
          large: [720, 720],
          xlarge: [2000, 2000],
          og_image: [1200, 630]
        }
      end

      # Bounding box for the rendition used by images embedded in rich text,
      # as [width, height].
      #
      # Separate from product_image_variant_sizes because it is the one
      # rendition that must not crop: those sizes are resize_to_fill, which
      # squares off whatever it is given — right for a gallery grid, wrong for
      # a diagram or a size chart inside a description, where the merchant
      # chose the aspect ratio. This bounds the longest side instead and leaves
      # the shape alone.
      attr_writer :rich_text_image_size

      def rich_text_image_size
        @rich_text_image_size ||= [1200, 1200]
      end

      # Content types accepted for uploaded product videos (media_type 'video').
      # Kept deliberately narrow — these three play natively in every current
      # browser, so a merchant never uploads a file their shoppers can't watch.
      attr_writer :video_content_types

      def video_content_types
        @video_content_types ||= %w[video/mp4 video/webm video/quicktime]
      end

      # Maximum size of an uploaded product video, in bytes.
      preference :max_video_upload_size, :integer, default: 524_288_000, env: 'SPREE_MAX_VIDEO_UPLOAD_SIZE' # 500 MB

      # Maximum size of a document a seller uploads for an onboarding
      # requirement, in bytes. Small on purpose: these are certificates and
      # registrations, and an unbounded upload is a way to fill a disk.
      preference :max_seller_document_upload_size, :integer, default: 20_971_520, env: 'SPREE_MAX_SELLER_DOCUMENT_UPLOAD_SIZE' # 20 MB

      # Largest file the Admin and Seller APIs accept for upload straight to
      # storage, in bytes. Digital products (courses, archives) can be large.
      preference :max_upload_size, :integer, default: 5_368_709_120, env: 'SPREE_MAX_UPLOAD_SIZE' # 5 GB

      # Largest file accepted as bytes in the upload request itself, in bytes.
      # Lower, because those bytes pass through the application.
      preference :max_multipart_upload_size, :integer, default: 10_485_760, env: 'SPREE_MAX_MULTIPART_UPLOAD_SIZE' # 10 MB

      # Days an uploaded file that was never attached to anything is kept
      # before the daily purge deletes it. Longer than an upload reference
      # stays valid (one day), so nothing a client can still attach is lost.
      preference :unattached_upload_retention_days, :integer, default: 2, env: 'SPREE_UNATTACHED_UPLOAD_RETENTION_DAYS'

      # Days an integration's call log is kept before the daily purge deletes
      # it. One setting for every integration that keeps a log.
      preference :integration_log_retention_days, :integer, default: 30, env: 'SPREE_INTEGRATION_LOG_RETENTION_DAYS'
      preference :non_expiring_credit_types, :array, default: [], deprecated: 'Nothing reads this in Spree 6 — store credits no longer carry a category, and expiry lives on Spree::GiftCard'
      preference :products_per_page, :integer, default: 12, deprecated: 'Nothing reads this in Spree 6 — pass per_page to the API instead'
      preference :restock_inventory, :boolean, default: true, deprecated: 'Restocking is decided per line item by Spree::ReturnLineItem#resellable'
      preference :return_eligibility_number_of_days, :integer, default: 365, deprecated: 'Use the return_window_days preference on Spree::Market, or a returns.create.validate hook'
      preference :reserve_stock_on, :string, default: 'checkout', deprecated: 'Nothing reads this in Spree 6 — see the stock_reservations_enabled preference on the store'
      preference :stock_reservations_enabled, :boolean, default: true, deprecated: 'Set it on the store instead' # Hold stock during checkout to prevent overselling
      preference :default_stock_reservation_ttl_minutes, :integer, default: 10, deprecated: 'Use the stock_reservation_ttl_minutes preference on the store'
      # Cross-store leak tripwire for development and test (never active in
      # production) — see Spree::StoreScopeGuard. 'log' warns about store-less
      # queries on store-owned tables inside API requests; 'raise' turns them
      # into failures (what this repo's API test suite runs); 'off' disables.
      preference :store_scope_guard, :string, default: 'log', env: 'SPREE_STORE_SCOPE_GUARD'
      # Tiered cart-expiry reaper (docs/plans/6.0-cart-order-split.md Decision 5)
      preference :guest_cart_expiry_days, :integer, default: 30, env: 'SPREE_GUEST_CART_EXPIRY_DAYS'
      preference :customer_cart_expiry_days, :integer, default: 90, env: 'SPREE_CUSTOMER_CART_EXPIRY_DAYS'
      preference :empty_cart_expiry_hours, :integer, default: 48, env: 'SPREE_EMPTY_CART_EXPIRY_HOURS'
      preference :show_variant_full_price, :boolean, default: false, deprecated: 'Nothing reads this in Spree 6 — a storefront decides how it renders prices'
      preference :show_products_without_price, :boolean, default: false, deprecated: 'Set it on the store instead'
      # Sends what AI agents say about the agent tools to spreecloud.io, so the
      # Spree team can fix the tools that mislead them (see
      # Spree::AgentTools::FeedbackReport). SPREE_AGENT_FEEDBACK_DISABLED,
      # SPREE_TELEMETRY_DISABLED or DO_NOT_TRACK turns it off as well.
      preference :agent_feedback_reporting_enabled, :boolean, default: true
      # Writes every agent tool event (calls, stuck agents, feedback) to the
      # Rails log (see Spree::AgentTools::EventLog).
      preference :log_agent_tool_events, :boolean, default: true
      # The daily update check also reports usage (see Spree::UpdateCheck).
      # SPREE_TELEMETRY_DISABLED or DO_NOT_TRACK turns it off as well.
      preference :telemetry_enabled, :boolean, default: true
      preference :tax_using_ship_address, :boolean, default: true, deprecated: 'Set it on the store instead'
      preference :track_inventory_levels, :boolean, default: true, deprecated: 'Set it on the store instead' # Determines whether to track on_hand values for variants / products.
      preference :track_price_history, :boolean, default: true, deprecated: 'Set it on the store instead' # Records price changes for Omnibus Directive compliance. Disable for non-EU stores.
      preference :price_history_retention_days, :integer, default: 30, deprecated: 'Set it on the store instead' # Days to retain price history records. Used by spree:price_history:prune rake task.
      # SPREE_UPDATE_CHECK_DISABLED turns it off as well; it never runs in the test environment or on CI.
      preference :update_check_enabled, :boolean, default: true
      preference :use_user_locale, :boolean, default: true, deprecated: true

      # Sets the path used for products, taxons and pages.
      preference :storefront_products_path, :string, default: 'products', deprecated: 'Nothing reads this in Spree 6 — storefront routes are owned by the storefront'
      preference :storefront_taxons_path, :string, default: 't', deprecated: 'Nothing reads this in Spree 6 — storefront routes are owned by the storefront'
      preference :storefront_pages_path, :string, default: 'pages', deprecated: 'Nothing reads this in Spree 6 — storefront routes are owned by the storefront'

      # coupon codes
      preference :coupon_codes_web_limit, :integer, default: 500, env: 'SPREE_COUPON_CODES_WEB_LIMIT' # number of coupon codes to be generated in the web process, more than this will be generated in a background job
      preference :coupon_codes_total_limit, :integer, default: 5000, env: 'SPREE_COUPON_CODES_TOTAL_LIMIT' # the maximum number of coupon codes to be generated

      # password reset
      preference :admin_password_reset_expires_in, :integer, default: 15, env: 'SPREE_ADMIN_PASSWORD_RESET_EXPIRES_IN' # admin password reset token expiration time in minutes
      preference :customer_password_reset_expires_in, :integer, default: 15, env: 'SPREE_CUSTOMER_PASSWORD_RESET_EXPIRES_IN' # password reset token expiration time in minutes

      # account lockout
      preference :max_failed_login_attempts, :integer, default: 5, env: 'SPREE_MAX_FAILED_LOGIN_ATTEMPTS' # failed login attempts before an account is locked
      preference :lockout_duration, :integer, default: 1800, env: 'SPREE_LOCKOUT_DURATION' # lockout duration in seconds (30 minutes)

      # password policy
      # NIST 800-63B recommends a length floor with no composition rules (no forced
      # symbols/digits, which push users toward predictable substitutions).
      preference :minimum_password_length, :integer, default: 8, env: 'SPREE_MINIMUM_PASSWORD_LENGTH'
      # bcrypt silently truncates past 72 bytes — without a cap a long passphrase and
      # its 72-byte prefix are the same password. A correctness guard, not policy.
      preference :maximum_password_length, :integer, default: ActiveModel::SecurePassword::MAX_PASSWORD_LENGTH_ALLOWED, env: 'SPREE_MAXIMUM_PASSWORD_LENGTH'
      # To replace the policy itself, assign Spree.password_validator — a class,
      # not a preference.

      # gift cards
      preference :gift_card_batch_web_limit, :integer, default: 500, env: 'SPREE_GIFT_CARD_BATCH_WEB_LIMIT' # number of gift card codes to be generated in the web process, more than this will be generated in a background job
      preference :gift_card_batch_limit, :integer, default: 50_000, env: 'SPREE_GIFT_CARD_BATCH_LIMIT'

      # imports
      preference :large_import_threshold, :integer, default: 500, env: 'SPREE_LARGE_IMPORT_THRESHOLD' # imports with more rows than this skip per-row UI broadcasts and use bulk processing
      # Largest CSV file an import accepts, in bytes.
      preference :max_import_file_size, :integer, default: 104_857_600, env: 'SPREE_MAX_IMPORT_FILE_SIZE' # 100 MB
      # Most rows one group may hold where an import type writes a whole group
      # at once, such as the lines of one order. A larger group fails instead of
      # being loaded into memory.
      preference :max_import_group_rows, :integer, default: 1_000, env: 'SPREE_MAX_IMPORT_GROUP_ROWS'

      # maintenance tasks
      # Turn off to run upgrade steps only from the command line: the dashboard
      # page and its Admin API endpoints are refused. For hosts where the people
      # holding a store's admin role are not the ones operating the installation,
      # such as a platform serving many merchants from one database.
      preference :maintenance_tasks_dashboard_enabled, :boolean, default: true, env: 'SPREE_MAINTENANCE_TASKS_DASHBOARD_ENABLED'
    end
  end
end
