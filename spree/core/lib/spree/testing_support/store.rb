# setup default store, to be always present
module Spree
  module TestingSupport
    module DefaultStore
      def create_default_store
        Spree::Store.create!(
          default: true,
          name: 'Spree Test Store',
          code: "spree_#{Spree::Store.unscoped.count + 1}",
          url: 'www.example.com',
          mail_from_address: 'no-reply@example.com',
          customer_support_email: 'support@example.com',
          new_order_notifications_email: 'store-owner@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: 'en',
          facebook: 'spreecommerce',
          twitter: 'spreecommerce',
          instagram: 'spreecommerce',
          meta_description: 'Sample store description.'
        )
      end
    end
  end
end

RSpec.configure do |config|
  config.include Spree::TestingSupport::DefaultStore

  config.before(:suite) do
    if defined?(ActiveSupport::SafeBuffer)
      ActiveSupport::SafeBuffer.class_eval do
        # Make Psych serialize SafeBuffer as a plain string
        def encode_with(coder)
          coder.represent_scalar(nil, to_s)
        end
      end
    end
  end

  config.before(:all) do
    unless self.class.metadata[:without_global_store]
      # Ensure locale is set to :en before creating store to avoid translation issues
      # when previous tests left the locale in a different language
      I18n.with_locale(:en) do
        Spree::Events.disable do
          # Countries are reference data rather than records, so there is
          # nothing to create — the store just names one.
          @default_country = Spree::Country.by_iso('US')
          @default_store = Spree::Store.find_by(default: true) || create_default_store
          unless @default_store.read_attribute(:default_country_code) == 'US'
            @default_store.update_column(:default_country_code, 'US')
          end
        end
      end
    end
  end

  # Reloaded before each example rather than after: the after hooks run
  # inside the example's transaction, so a reload there still sees the
  # example's writes, and the next example would start from values the
  # database no longer holds. Setting a preference to such a stale value is
  # no change to Rails, so it would never be saved.
  config.before(:each) do
    @default_store&.reload unless self.class.metadata[:without_global_store]
  end

  config.after(:each) do
    unless self.class.metadata[:without_global_store]
      # The shared +@default_store+ Ruby object lives across the whole
      # +before(:all)+ block, so AR association caches (+default_market+,
      # +channels+, etc.) and per-instance memos (+@has_markets+) need to
      # be cleared between examples or stale +nil+s leak across tests.
      if @default_store
        %i[default_market markets products promotions payment_methods].each do |name|
          @default_store.association(name).reset if @default_store.association_cached?(name)
        end
        @default_store.remove_instance_variable(:@has_markets) if @default_store.instance_variable_defined?(:@has_markets)
      end
    end
  end

  config.after(:all) do
    clear_enqueued_jobs
  end
end
