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

    STATUSES = %w[not_configured not_connected connected outdated].freeze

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
    # - `connected`: an endpoint delivers to {#url}
    # - `outdated`: an endpoint still delivers to a storefront URL the store no longer uses
    #
    # @return [String] one of {STATUSES}
    def status
      return 'not_configured' if url.nil?
      return 'connected' if current_endpoint

      outdated_endpoint ? 'outdated' : 'not_connected'
    end

    # The endpoint at {#url}, or else the outdated one.
    #
    # @return [Spree::WebhookEndpoint, nil]
    def endpoint
      current_endpoint || outdated_endpoint
    end

    # @return [Array<String>]
    def subscriptions
      SUBSCRIPTIONS
    end

    # Creates the endpoint at {#url}, subscribed to {SUBSCRIPTIONS}, and
    # removes an outdated one it replaces. The new endpoint reveals its secret
    # once, through {#endpoint}.
    #
    # @return [Boolean] false with {#errors} set when nothing was created
    def connect
      return fail_with(:not_configured) if status == 'not_configured'
      return fail_with(:already_connected) if status == 'connected'

      replaced = outdated_endpoint
      store.class.transaction do
        @current_endpoint = store.webhook_endpoints.create!(name: ENDPOINT_NAME, url: url, subscriptions: SUBSCRIPTIONS)
        replaced&.destroy!
      end
      @outdated_endpoint = nil
      true
    rescue ActiveRecord::RecordInvalid => e
      errors.merge!(e.record.errors)
      false
    end

    # Points the outdated endpoint at {#url}. It keeps its secret, so a
    # storefront that moved to a new address keeps verifying deliveries.
    #
    # @return [Boolean] false with {#errors} set when nothing was updated
    def repoint
      return fail_with(:not_outdated) unless status == 'outdated'

      endpoint = outdated_endpoint
      unless endpoint.update(url: url)
        errors.merge!(endpoint.errors)
        return false
      end

      @current_endpoint = endpoint
      @outdated_endpoint = nil
      true
    end

    # The endpoint {#repoint} would move, or {#connect} would remove.
    #
    # @return [Spree::WebhookEndpoint, nil]
    def outdated_endpoint
      return @outdated_endpoint if defined?(@outdated_endpoint)

      @outdated_endpoint = url && store.webhook_endpoints.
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
