require 'stripe'
require 'spree_core'
require 'spree_stripe_tax/engine'

module SpreeStripeTax
  # Stamped on every tax line this gem writes, and the wire name of the engine.
  PROVIDER_ID = 'stripe_tax'.freeze

  # Pinned per request. Stripe.api_version stays whatever spree_stripe set,
  # because the two gems share the process. This version accepts a tax_date
  # up to 31 days either side of today.
  STRIPE_API_VERSION = '2024-09-30.acacia'.freeze

  # Stripe prices one calculation at a time. A checkout waits inside the cart
  # transaction, so these stay short.
  DEFAULT_OPEN_TIMEOUT = 2.0
  DEFAULT_READ_TIMEOUT = 6.0

  # Stripe's tax ID types, from the Tax Calculation resource in stripe 18.4.
  # `unknown` is left out: sending it would make Stripe refuse the quote.
  TAX_ID_TYPES = %w[
    ad_nrt ae_trn al_tin am_tin ao_tin ar_cuit au_abn au_arn aw_tin az_tin
    ba_tin bb_tin bd_bin bf_ifu bg_uic bh_vat bj_ifu bo_tin br_cnpj br_cpf
    bs_tin by_tin ca_bn ca_gst_hst ca_pst_bc ca_pst_mb ca_pst_sk ca_qst
    cd_nif ch_uid ch_vat cl_tin cm_niu cn_tin co_nit cr_tin cv_nif de_stn
    do_rcn ec_ruc eg_tin es_cif et_tin eu_oss_vat eu_vat gb_vat ge_vat gn_nif
    hk_br hr_oib hu_tin id_npwp il_vat in_gst is_vat jp_cn jp_rn jp_trn ke_pin
    kg_tin kh_tin kr_brn kz_bin la_tin li_uid li_vat lk_vat ma_vat md_vat
    me_pib mk_vat mr_nif mx_rfc my_frp my_itn my_sst ng_tin no_vat no_voec
    np_pan nz_gst om_vat pe_ruc ph_tin pl_nip ro_tin rs_pib ru_inn ru_kpp
    sa_vat sg_gst sg_uen si_tin sn_ninea sr_fin sv_nit th_vat tj_tin tr_tin
    tw_vat tz_vat ua_vat ug_tin us_ein uy_ruc uz_tin uz_vat ve_rif vn_tin
    za_vat zm_tin zw_tin
  ].freeze

  class Error < StandardError; end

  # A Stripe call that did not return a calculation. TaxProvider reads the
  # status and the error type to decide an outage from a refusal. The Stripe
  # exception itself stays in the client.
  class RequestError < Error
    attr_reader :status, :details

    # @param message [String, nil]
    # @param status [Integer, nil] the HTTP status, nil when nothing answered
    # @param details [Hash, nil] +'code'+, +'param'+ and +'type'+ from the Stripe error
    def initialize(message = nil, status: nil, details: nil)
      @status = status
      @details = details
      super(message)
    end
  end

  # @return [Float] seconds to wait for a connection to Stripe
  def self.open_timeout
    Float(ENV.fetch('SPREE_STRIPE_TAX_OPEN_TIMEOUT', DEFAULT_OPEN_TIMEOUT))
  end

  # @return [Float] seconds to wait for Stripe's response
  def self.read_timeout
    Float(ENV.fetch('SPREE_STRIPE_TAX_READ_TIMEOUT', DEFAULT_READ_TIMEOUT))
  end

  # The one origin of an item that is not split by its units: a fulfillment,
  # a fee, an exchange line, or a line item with no fulfillment yet. Without a
  # fulfillment of its own that is not canceled, the owner's first such one or
  # the store's default location is used.
  #
  # @param owner [Spree::Cart, Spree::Order]
  # @param item [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem, nil]
  # @return [Spree::StockLocation, nil]
  def self.origin_location(owner, item: nil)
    from_item = case item
                when Spree::Fulfillment then item.stock_location
                when Spree::LineItem then live_fulfillment(item.fulfillments)&.stock_location
                when Spree::ExchangeLineItem then item.exchange&.stock_location
                end
    return from_item if from_item

    live_fulfillment(owner.fulfillments)&.stock_location || fallback_origin(owner.store)
  end

  # A canceled fulfillment ships nothing, so its location is no origin.
  def self.live_fulfillment(fulfillments)
    fulfillments.find { |fulfillment| !fulfillment.canceled? }
  end
  private_class_method :live_fulfillment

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

  # Street, city and a country Spree knows always; a postal code and a state
  # code where the country's addresses carry them.
  #
  # @param location [Spree::StockLocation, nil]
  # @return [Boolean]
  def self.complete_address?(location)
    return false if location.nil?
    return false if [location.address1, location.city, location.country_code].any?(&:blank?)

    country = Spree::Country.by_iso(location.country_code)
    return false if country.nil?
    return false if location.zipcode.blank? && country.zipcode_required?

    location.state_code.present? || !country.states_required?
  end
end
