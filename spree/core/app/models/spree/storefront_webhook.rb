module Spree
  # The webhook endpoint that keeps the store's Next.js storefront in sync.
  # The storefront receives events at a fixed path on its own origin and
  # refreshes its caches when catalog data changes, so a product taken down
  # leaves search at once instead of when the cache expires.
  #
  # Nothing here runs on its own: the storefront can verify deliveries only
  # once the merchant sets the endpoint's secret in its environment, so the
  # endpoint is created when the merchant asks and its secret shown once.
  class StorefrontWebhook
    include ActiveModel::Model

    # Where the storefront receives webhooks (spree/storefront:
    # src/app/api/webhooks/spree/route.ts).
    PATH = '/api/webhooks/spree'.freeze

    # The events the storefront refreshes its caches on. Its email events are
    # left out: Spree sends those emails itself unless the merchant turns them
    # off, and the storefront would send each a second time.
    SUBSCRIPTIONS = %w[
      product.created
      product.updated
      product.deleted
      product.activated
      product.approved
      product.drafted
      product.archived
      collection.published
      collection.unpublished
      product_collection.created
      product_collection.deleted
      store.updated
    ].freeze

    STATUSES = %w[not_configured not_connected connected incomplete outdated].freeze

    ENDPOINT_NAME = 'Storefront'.freeze

    attr_reader :store

    # @param store [Spree::Store]
    def initialize(store)
      @store = store
    end

    # Where the storefront receives webhooks, or nil while the store has no
    # storefront URL. The fallbacks {Spree::Store#storefront_url} uses for
    # email links (the backend's own URL among them) are not a storefront.
    #
    # @return [String, nil]
    def url
      origin = store.preferred_storefront_url
      "#{origin}#{PATH}" if origin.present?
    end

    # - `not_configured`: the store has no storefront URL
    # - `not_connected`: no endpoint delivers to the storefront
    # - `connected`: an endpoint at {#url} receives every event in {SUBSCRIPTIONS}
    # - `incomplete`: an endpoint at {#url} misses some of them, say one made for storefront emails
    # - `outdated`: the endpoint {#connect} made still delivers to a storefront URL the store no longer uses
    #
    # @return [String] one of {STATUSES}
    def status
      return 'not_configured' if url.nil?
      return missing_subscriptions.empty? ? 'connected' : 'incomplete' if current_endpoint

      outdated_endpoint ? 'outdated' : 'not_connected'
    end

    # The events in {SUBSCRIPTIONS} the endpoint at {#url} does not receive.
    #
    # @return [Array<String>]
    def missing_subscriptions
      return SUBSCRIPTIONS unless current_endpoint

      SUBSCRIPTIONS.reject { |event| current_endpoint.subscribed_to?(event) }
    end

    # The endpoint at {#url}, or else the outdated one.
    #
    # @return [Spree::WebhookEndpoint, nil]
    def endpoint
      current_endpoint || outdated_endpoint
    end

    # The events the endpoint receives once {#connect} or {#update_endpoint}
    # has run: {SUBSCRIPTIONS}, plus those the existing endpoint already
    # receives (its email events, for one). An endpoint subscribed to every
    # event stays subscribed to every event.
    #
    # @return [Array<String>]
    def subscriptions
      return @subscriptions if defined?(@subscriptions)

      existing = endpoint if %w[outdated incomplete].include?(status)
      @subscriptions = if existing.nil? then SUBSCRIPTIONS
                       elsif existing.subscriptions.empty? then []
                       else existing.subscriptions | SUBSCRIPTIONS
                       end
    end

    # Creates the endpoint at {#url}, subscribed to {#subscriptions}, and
    # removes an outdated one it replaces. The new endpoint reveals its secret
    # once, through {#endpoint}.
    #
    # @return [Boolean] false with {#errors} set when nothing was created
    def connect
      return fail_with(:not_configured) if status == 'not_configured'
      return fail_with(:already_connected) if %w[connected incomplete].include?(status)

      replaced = outdated_endpoint
      events = subscriptions
      store.class.transaction do
        @current_endpoint = store.webhook_endpoints.create!(name: ENDPOINT_NAME, url: url, subscriptions: events)
        replaced&.destroy!
      end
      @outdated_endpoint = nil
      true
    rescue ActiveRecord::RecordInvalid => e
      errors.merge!(e.record.errors)
      false
    end

    # Brings the existing endpoint up to date and keeps its secret: points an
    # outdated one at {#url}, so a storefront that moved keeps verifying
    # deliveries, and subscribes an incomplete one to the events it misses.
    #
    # @return [Boolean] false with {#errors} set when nothing was updated
    def update_endpoint
      return fail_with(:nothing_to_update) unless %w[outdated incomplete].include?(status)

      existing = endpoint
      events = subscriptions
      unless existing.update(url: url, subscriptions: events)
        errors.merge!(existing.errors)
        return false
      end

      @current_endpoint = existing
      @outdated_endpoint = nil
      true
    end

    # The endpoint {#connect} made, now at another storefront URL: the one
    # {#update_endpoint} would move, or {#connect} would remove. Endpoints the
    # merchant added for another storefront, such as a staging one, are left
    # alone.
    #
    # @return [Spree::WebhookEndpoint, nil]
    def outdated_endpoint
      return @outdated_endpoint if defined?(@outdated_endpoint)

      @outdated_endpoint = url && store.webhook_endpoints.
                           where(name: ENDPOINT_NAME).
                           where(Spree::WebhookEndpoint.arel_table[:url].matches("%#{PATH}")).
                           where.not(url: url).
                           order(created_at: :desc).
                           first
    end

    private

    def current_endpoint
      return @current_endpoint if defined?(@current_endpoint)

      @current_endpoint = url && store.webhook_endpoints.find_by(url: url)
    end

    def fail_with(reason)
      errors.add(:base, reason)
      false
    end
  end
end
