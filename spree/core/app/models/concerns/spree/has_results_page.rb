module Spree
  # The panel page the done email of an import or export links to.
  #
  # The including model answers `default_results_url`: where the page is when
  # nobody named one, as for a record an agent created over MCP.
  module HasResultsPage
    extend ActiveSupport::Concern

    included do
      # Absolute URL of the caller's own view, captured at create and
      # validated against the store's allowed origins.
      preference :results_url, :string, default: nil
    end

    # Public API name for the +results_url+ preference (read/write symmetry).
    # String preferences round-trip nil as "" — normalize blank to nil.
    # @return [String, nil]
    def results_url
      preferred_results_url.presence
    end

    def results_url=(value)
      self.preferred_results_url = value
    end

    # The results page with this record named in its query (`?export=<id>`,
    # `?import=<id>`), which is how the page knows what to open.
    # @return [String, nil] nil when the caller's URL cannot be parsed
    def results_page_url
      uri = URI.parse(results_url || default_results_url)
      params = URI.decode_www_form(uri.query.to_s).reject { |key, _| key == event_prefix }
      uri.query = URI.encode_www_form(params << [event_prefix, prefixed_id])
      uri.to_s
    rescue URI::InvalidURIError
      nil
    end

    private

    # @return [String] root of the panel the record was created for
    def panel_root_url
      if seller
        "#{Spree::Sellers::PanelUrl.call(store: store)}/#{seller.prefixed_id}"
      else
        "#{Spree::Stores::DashboardUrl.call(store: store)}/#{store.prefixed_id}"
      end
    end
  end
end
