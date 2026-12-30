require 'avatax'
require 'spree_core'
require 'spree_avalara/engine'

module SpreeAvalara
  def self.queue
    @queue ||= Spree.queues.default
  end

  # Stamped on every Spree::TaxLine this gem writes, and the value it scopes its
  # own rows by when it sweeps them. Also what the Integration's wire shorthand
  # derives to, so the two can never drift apart.
  PROVIDER_ID = 'avalara'.freeze

  # The name and the identifier Avalara issued for the certified Spree
  # integration, sent as the first two fields of the X-Avalara-Client header —
  # renaming either detaches the gem from that certification.
  APP_NAME = 'SpreebySpark;a0n0b00000PqwGxAAJ'.freeze
  APP_VERSION = Spree.version

  # Order metadata keys a filed sale is stamped with: the Avalara company it was
  # filed under, and the id Avalara gave the document.
  COMPANY_CODE_KEY = 'avalara_company_code'.freeze
  TRANSACTION_ID_KEY = 'avalara_transaction_id'.freeze
  FILING_STAMP_KEYS = [COMPANY_CODE_KEY, TRANSACTION_ID_KEY].freeze

  # Deployment configuration rather than merchant preferences: how long a
  # checkout waits on Avalara is an infrastructure decision, and an estimate runs
  # inside the cart's own transaction, so a slow response holds a lock.
  DEFAULT_OPEN_TIMEOUT = 2.0
  DEFAULT_READ_TIMEOUT = 6.0

  class Error < StandardError; end

  # Raised when a store has no active Avalara integration but its market points
  # at this provider. Tax calculation fails closed, so this surfaces rather than
  # letting an order be placed with no tax at all.
  class NotConfiguredError < Error; end

  # An AvaTax call that did not succeed, carrying the HTTP status and Avalara's
  # own parsed error payload so callers can tell a duplicate document from a
  # rejected credential without re-reading the response.
  # An AvaTax call that did not do what was asked — deliberately this gem's own
  # class and nothing of core's. Whether a given failure means "could not ask"
  # or "was told no" is a judgement about status codes, and TaxProvider makes it
  # at the contract boundary rather than the hierarchy making it here.
  class RequestError < Error
    attr_reader :status, :details, :request

    # @param message [String, nil]
    # @param status [Integer, nil] the HTTP status, nil for a transport failure
    # @param details [Hash, nil] Avalara's `error` object, parsed
    # @param request [Hash, nil] the model the call sent, which Avalara's
    #   `refersTo` indexes into
    def initialize(message = nil, status: nil, details: nil, request: nil)
      @status = status
      @details = details
      @request = request

      super(message)
    end
  end

  # @return [Float] seconds to wait for a connection to Avalara
  def self.open_timeout
    Float(ENV.fetch('SPREE_AVALARA_OPEN_TIMEOUT', DEFAULT_OPEN_TIMEOUT))
  end

  # @return [Float] seconds to wait for Avalara's response
  def self.read_timeout
    Float(ENV.fetch('SPREE_AVALARA_READ_TIMEOUT', DEFAULT_READ_TIMEOUT))
  end

  # Avalara keys exemption certificates and reporting to this, so it has to be
  # stable for the buyer rather than per order.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @return [String]
  def self.customer_code(owner)
    owner.customer&.prefixed_id.presence || owner.email.presence || owner.prefixed_id
  end

  # The Avalara company a sale is reported under.
  #
  # A placed order stays with the company its sale was filed under, which
  # commit records on it, so its void, credits and replacements reach the same
  # books whatever the settings say by then. An order placed before sales
  # recorded their company went to the integration's, the only one there was.
  #
  # A cart or a draft order is reported under the company of the business
  # entity that sells it.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @param integration [SpreeAvalara::Integration]
  # @return [String]
  def self.company_code(owner, integration)
    return selling_company_code(owner, integration) unless owner.is_a?(Spree::Order) && owner.completed_at.present?

    (owner.metadata || {})[COMPANY_CODE_KEY].presence || integration.preferred_company_code
  end

  # The code of the business entity that makes a sale, and the integration's
  # own where that entity records none, as in a store with one company.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @param integration [SpreeAvalara::Integration]
  # @return [String]
  def self.selling_company_code(owner, integration)
    selling_entity(owner)&.external_id_for(PROVIDER_ID).presence || integration.preferred_company_code
  end

  # The business entity that makes a sale, resolved as
  # Spree::Invoice.issuer_for resolves it: the one on the sale's market, or the
  # store's default. Nil for a sale by sellers who remit their own tax, which
  # no business entity makes; it is reported under the integration's company.
  #
  # A cart has no seller of its own, so its lines answer. One that mixes such a
  # seller's lines with others is quoted as the business entity's, because a
  # quote names one company.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @return [Spree::BusinessEntity, nil]
  def self.selling_entity(owner)
    seller_ids = owner.is_a?(Spree::Order) ? [owner.seller_id] : owner.line_items.map(&:seller_id).uniq
    return if seller_ids.any? && seller_ids.exclude?(nil) &&
              Spree::Seller.with_deleted.where(id: seller_ids).where.not(tax_remittance: 'platform').count == seller_ids.size

    owner.market&.business_entity || owner.store&.default_business_entity
  end

  # Where a sale ships from, which decides the origin jurisdiction. Avalara
  # refuses a document with no origin at all, and a cart has no fulfillment
  # until delivery is proposed — every recalculation before that would fail — so
  # the store's own default location stands in until one exists.
  #
  # Deliberately read-only: Store#default_stock_location creates a location when
  # the store has none, and pricing tax must not write inventory records.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @param item [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem, nil]
  # @return [Spree::StockLocation, nil]
  def self.origin_location(owner, item: nil)
    from_item = case item
                when Spree::Fulfillment then item.stock_location
                when Spree::LineItem then item.fulfillments.first&.stock_location
                when Spree::ExchangeLineItem then item.exchange&.stock_location
                end
    return from_item if from_item

    owner.fulfillments.first&.stock_location || fallback_origin(owner.store)
  end

  # A document's shipTo: where every line goes when they all go to one place,
  # such as the counter an order is collected from, and the tax address when
  # they part ways. It decides no figure, as each line carries its own.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @param items [Array] the lines the document carries
  # @return [Spree::Address, nil]
  def self.document_destination(owner, items)
    # A line with no destination of its own is taxed at this one, so a lone counter must not stand in for it.
    return owner.tax_address if items.any? { |item| owner.tax_address_for(item).nil? }

    destinations = owner.tax_addresses(items)
    destinations.one? ? destinations.first : owner.tax_address
  end

  # Where a sale ships from before any fulfillment says so: the store's
  # default first-party location, or its first one. The setup check reads
  # the same rule, so its warning names what is actually sent.
  #
  # @param store [Spree::Store, nil]
  # @return [Spree::StockLocation, nil]
  def self.fallback_origin(store)
    locations = store&.stock_locations&.first_party

    locations&.find_by(default: true) || locations&.first
  end

  # Avalara's length limit for a reporting location code.
  REPORTING_LOCATION_CODE_LIMIT = 50

  # Which of the merchant's locations a document is reported under: the admin
  # names of the locations its items ship from, read through the same origins
  # the line-level shipFrom uses so the two cannot disagree.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @param items [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem>]
  # @return [String, nil] nil when no location has an admin name
  def self.reporting_location_code(owner, items)
    items = [nil] if items.blank?
    names = items.filter_map { |item| origin_location(owner, item: item)&.admin_name.presence }.uniq

    names.join(',').first(REPORTING_LOCATION_CODE_LIMIT).presence
  end

  # The return, claim or exchange a post-sale line belongs to, whose number
  # keys the documents filed for it.
  #
  # @param item [Spree::ReturnLineItem, Spree::ClaimLineItem, Spree::ExchangeLineItem, nil]
  # @return [Spree::Return, Spree::Claim, Spree::Exchange, nil]
  def self.post_sale_record(item)
    case item
    when Spree::ReturnLineItem then item.return
    when Spree::ClaimLineItem then item.claim
    when Spree::ExchangeLineItem then item.exchange
    end
  end
end
