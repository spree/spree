module SpreeStripeTax
  # A Stripe client that does not touch Stripe.api_version or the global timeouts.
  # spree_stripe shares this process and reads both. Stripe::StripeClient takes
  # no timeouts, so this builds the same configuration it builds, with them.
  class Client
    # Keys a log must not keep. An address and a tax id are the buyer's, and
    # Stripe's authentication message can quote the key.
    UNLOGGED_FIELDS = %w[address tax_ids api_key].freeze

    attr_reader :log

    # @param api_key [String] restricted key, sent as the Authorization header
    # @param log [#call, nil] receives each call as `operation:, status:,
    #   duration_ms:, request:, response:, error:`; nil records nothing
    def initialize(api_key:, log: nil)
      @api_key = api_key
      @log = log
    end

    # Lists registrations. A calculation costs money, so the connection check
    # must not create one. This shows the key can read registrations, not that
    # it can quote.
    #
    # @return [Hash]
    def ping
      request(:ping, { limit: 1 }) { registrations.list({ limit: 1 }) }
    end

    # Every tax code. Stripe's list has no search parameter, so the provider
    # filters a cached copy.
    #
    # @return [Array<Hash>] Stripe's tax code records
    def list_tax_codes
      pages = []
      params = { limit: 100 }
      cursor = nil
      loop do
        page = request(:list_tax_codes, params) { tax_codes.list(params) }
        rows = page_records(page)
        refuse_empty_page if rows.empty? && pages.any?
        pages.concat(rows)
        break unless page['has_more']

        cursor = next_cursor(rows, cursor)
        params = { limit: 100, starting_after: cursor }
      end
      pages
    end

    # Line and shipping breakdowns are expandable. amount_tax comes back without
    # them, and a non-zero tax then fails the jurisdiction check.
    EXPAND = ['line_items', 'line_items.data.tax_breakdown', 'shipping_cost.tax_breakdown'].freeze

    # The provider sends at most 100 line items, which the expanded list
    # holds in full.
    #
    # @param params [Hash] a Tax Calculation create body, without +expand+
    # @return [Hash] the calculation, with its line items
    def create_calculation(params)
      params = params.merge(expand: EXPAND)
      request(:create_calculation, params) { calculations.create(params) }
    end

    private

    attr_reader :api_key

    # No retries. An estimate runs inside the cart transaction, and a retry
    # holds that lock after the read timeout has already been spent.
    def requestor
      @requestor ||= Stripe::APIRequestor.new(
        Stripe::StripeConfiguration.client_init(
          api_key: api_key,
          api_version: SpreeStripeTax::STRIPE_API_VERSION,
          open_timeout: SpreeStripeTax.open_timeout,
          read_timeout: SpreeStripeTax.read_timeout,
          max_network_retries: 0
        )
      )
    end

    def calculations
      @calculations ||= Stripe::Tax::CalculationService.new(requestor)
    end

    def registrations
      @registrations ||= Stripe::Tax::RegistrationService.new(requestor)
    end

    def tax_codes
      @tax_codes ||= Stripe::TaxCodeService.new(requestor)
    end

    # An empty page that still says there is another page would ask for the
    # same page forever, and a later empty page would leave the list short.
    def page_records(page)
      rows = Array(page['data'])
      refuse_empty_page if page['has_more'] && rows.empty?
      rows
    end

    def refuse_empty_page
      raise RequestError.new('Stripe Tax returned another page with no records.')
    end

    # A missing id, or the same id as the page just read, would ask Stripe for
    # that page again.
    def next_cursor(rows, previous)
      cursor = rows.last&.[]('id')
      raise RequestError.new('Stripe Tax repeated a pagination cursor.') if cursor.blank? || cursor == previous

      cursor
    end

    def request(operation, payload = nil)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      response = yield
      body = response.to_hash.deep_stringify_keys

      log_call(operation, payload, started, status: response.try(:last_response)&.http_status, response: body) if log

      body
    rescue Stripe::StripeError => error
      log_call(operation, payload, started, status: error.try(:http_status), error: error.class.name) if log

      raise RequestError.new(
        failure_message(error),
        status: error.try(:http_status),
        details: {
          'code' => error.code,
          'param' => error.try(:param),
          'type' => error.class.name
        }
      )
    end

    def log_call(operation, payload, started, status:, response: nil, error: nil)
      duration = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
      log.call(operation: operation.to_s, status: status, duration_ms: duration,
               request: filtered(payload.is_a?(Hash) ? payload.deep_stringify_keys : payload),
               response: filtered(response), error: error)
    end

    # The response is already string-keyed. A request payload may still use symbols.
    def filtered(body)
      return body unless body.is_a?(Hash)

      @parameter_filter ||= ActiveSupport::ParameterFilter.new(UNLOGGED_FIELDS.map { |field| /\A#{field}\z/ })
      @parameter_filter.filter(body)
    end

    # Stripe's own text for a bad key quotes part of the key.
    def failure_message(error)
      return 'Invalid Stripe API key or insufficient permissions.' if error.is_a?(Stripe::AuthenticationError) || error.is_a?(Stripe::PermissionError)

      error.message
    end
  end
end
