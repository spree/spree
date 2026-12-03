module Spree
  class CreditCard < Spree.base_class
    has_prefix_id :card  # Stripe: card_

    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::PaymentSourceConcern

    if defined?(Spree::Security::CreditCards)
      include Spree::Security::CreditCards
    end

    acts_as_paranoid

    belongs_to :payment_method
    belongs_to :customer, class_name: Spree.customer_class.to_s, optional: true
    include Spree::DeprecatedCustomerAlias
    belongs_to :gateway_customer, class_name: 'Spree::GatewayCustomer', optional: true

    has_many :payments, as: :source

    self.whitelisted_ransackable_attributes = %w[payment_method_id]

    before_save :set_last_digits

    after_save :ensure_one_default

    # The provider may keep the card as well and go on offering it.
    after_destroy_commit :remove_from_payment_provider, if: :has_payment_profile?

    # As of rails 4.2 string columns always return strings, we can override it on model level.
    attribute :month, ActiveRecord::Type::Integer.new
    attribute :year,  ActiveRecord::Type::Integer.new

    attr_reader :number, :verification_value
    attr_accessor :encrypted_data,
                  :imported,
                  :manual_entry

    with_options if: :require_card_numbers?, on: :create do
      validates :month, :year, numericality: { only_integer: true }
      validates :number, :verification_value, presence: true, unless: :imported
      validates :name, presence: true
    end

    # Prevents saving the same physical card (same gateway fingerprint + expiry)
    # twice for a user and payment method. Guest payment sources are not saved
    # cards owned by a customer, so they are excluded from this validation.
    validate :fingerprint_not_duplicated, if: -> { fingerprint.present? && user_id.present? }
    validate :not_already_in_wallet, on: :create

    scope :with_payment_profile, -> { where.not(gateway_customer_profile_id: nil) }
    scope :capturable, -> { where.not(gateway_customer_profile_id: nil).or(where.not(gateway_payment_profile_id: nil)) }
    scope :default, -> { where(default: true) }
    scope :not_expired, lambda {
      where('CAST(spree_credit_cards.year AS DECIMAL) > ?', Time.current.year).
        or(where('CAST(spree_credit_cards.year AS DECIMAL) = ?', Time.current.year).
           where('CAST(spree_credit_cards.month AS DECIMAL) >= ?', Time.current.month))
    }
    scope :not_removed, -> { where(deleted_at: nil) }

    # Matches saved cards by the gateway's stable card fingerprint plus expiry,
    # used to reuse an existing card instead of saving a duplicate when a gateway
    # issues a fresh payment method id for the same physical card.
    #
    # @param fingerprint [String] gateway card fingerprint
    # @param month [Integer, String] expiry month
    # @param year [Integer, String] expiry year
    scope :by_fingerprint, ->(fingerprint, month, year) {
      where(fingerprint: fingerprint).
        where("CAST(#{table_name}.month AS DECIMAL) = ?", month).
        where("CAST(#{table_name}.year AS DECIMAL) = ?", year)
    }

    alias_attribute :brand, :cc_type
    alias_attribute :last4, :last_digits

    store_accessor :metadata, :wallet

    # Returns the type of wallet the card is associated with, eg. "apple_pay", "google_pay", etc.
    # @return [String]
    def wallet_type
      wallet&.[]('type')
    end

    CARD_TYPES = {
      visa: /^4\d{12}(\d{3})?(\d{3})?$/,
      master: /^(5[1-5]\d{4}|677189|222[1-9]\d{2}|22[3-9]\d{3}|2[3-6]\d{4}|27[01]\d{3}|2720\d{2})\d{10}$/,
      discover: /^(6011|65\d{2}|64[4-9]\d)\d{12}|(62\d{14})$/,
      american_express: /^3[47]\d{13}$/,
      diners_club: /^3(0[0-5]|[68]\d)\d{11}$/,
      jcb: /^35(28|29|[3-8]\d)\d{12}$/,
      switch: /^6759\d{12}(\d{2,3})?$/,
      solo: /^6767\d{12}(\d{2,3})?$/,
      dankort: /^5019\d{12}$/,
      maestro: /^(5[06-8]|6\d)\d{10,17}$/,
      forbrugsforeningen: /^600722\d{10}$/,
      laser: /^(6304|6706|6709|6771(?!89))\d{8}(\d{4}|\d{6,7})?$/
    }.freeze

    def expiry=(expiry)
      return unless expiry.present?

      self[:month], self[:year] =
        if expiry =~ /\d{2}\s?\/\s?\d{2,4}/ # will match mm/yy and mm / yyyy
          expiry.delete(' ').split('/')
        elsif match = expiry.match(/(\d{2})(\d{2,4})/) # will match mmyy and mmyyyy
          [match[1], match[2]]
        end
      if self[:year]
        self[:year] = "20#{self[:year]}" if (self[:year] / 100).zero?
        self[:year] = self[:year].to_i
      end
      self[:month] = self[:month].to_i if self[:month]
    end

    def number=(num)
      @number = begin
                  num.gsub(/[^0-9]/, '')
                rescue StandardError
                  nil
                end
    end

    # cc_type is set by jquery.payment, which helpfully provides different
    # types from Active Merchant. Converting them is necessary.
    def cc_type=(type)
      self[:cc_type] = case type
                       when 'mastercard', 'maestro' then 'master'
                      when 'amex' then 'american_express'
                       when 'dinersclub' then 'diners_club'
                       when '' then try_type_from_number
                       else type
                       end
    end

    alias_method :brand=, :cc_type=

    def verification_value=(value)
      @verification_value = value.to_s.gsub(/\s/, '')
    end

    # Returns the last 4 digits of the card number.
    # @return [String], eg. "4338"
    def set_last_digits
      self.last_digits ||= number.to_s.length <= 4 ? number : number.to_s.slice(-4..-1)
    end

    def try_type_from_number
      numbers = number.delete(' ') if number
      CARD_TYPES.find { |type, pattern| return type.to_s if numbers =~ pattern }.to_s
    end

    def verification_value?
      verification_value.present?
    end

    # Show the card number, with all but last 4 numbers replace with "X". (XXXX-XXXX-XXXX-4338)
    # @return [String]
    def display_number
      "XXXX-XXXX-XXXX-#{last_digits}"
    end

    # Show the card brand, eg. "VISA", "MASTERCARD", etc.
    # @return [String]
    def display_brand
      brand.present? ? brand.upcase : I18n.t('spree.no_cc_type')
    end

    # Returns the first name of the cardholder.
    # @return [String]
    def first_name
      name.to_s.split(/[[:space:]]/, 2)[0]
    end

    # Returns the last name of the cardholder.
    # @return [String]
    def last_name
      name.to_s.split(/[[:space:]]/, 2)[1]
    end

    def self.json_api_permitted_attributes
      [
        'number', 'month', 'year', 'expiry', 'verification_value', 'first_name', 'last_name',
        'cc_type', 'gateway_customer_profile_id', 'gateway_payment_profile_id', 'last_digits',
        'name', 'encrypted_data', 'address_id', 'created_at', 'updated_at', 'user_id',
        'payment_method_id', 'default', 'deleted_at'
      ]
    end

    private

    # month/year are varchar columns exposed as integer attributes, so the
    # match must go through #by_fingerprint's decimal cast rather than a plain
    # equality (which Postgres rejects as `character varying = integer`).
    def fingerprint_not_duplicated
      duplicates = self.class.where(customer_id: customer_id, payment_method_id: payment_method_id).
                   by_fingerprint(fingerprint, month, year)
      duplicates = duplicates.where.not(id: id) if persisted?

      errors.add(:fingerprint, :taken) if duplicates.exists?
    end

    def not_already_in_wallet
      return if imported || user_id.blank? || gateway_payment_profile_id.blank?

      duplicates = self.class.where(
        user_id: user_id,
        payment_method_id: payment_method_id,
        gateway_payment_profile_id: gateway_payment_profile_id
      )

      errors.add(:base, :already_saved) if duplicates.exists?
    end

    def require_card_numbers?
      !encrypted_data.present? && !has_payment_profile?
    end

    def ensure_one_default
      if customer_id && default
        CreditCard.where(default: true, customer_id: customer_id).where.not(id: id).
          update_all(default: false)
      end
    end

    def remove_from_payment_provider
      Spree::Payments::RemoveSavedCardJob.perform_later(id)
    end
  end
end
