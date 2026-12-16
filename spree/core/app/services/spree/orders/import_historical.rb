module Spree
  module Orders
    # Writes one historical order brought over from another platform: a sale
    # that already happened, stated in the money its file gives.
    #
    # An imported order is history, not a sale. It is written directly as a
    # placed order, with no cart, no checkout, no re-pricing, no tax
    # calculation and no stock movement, and nothing is published or emailed
    # (docs/plans/6.2-csv-import-presets-and-order-import.md, section 2). This
    # is the only path that brings such orders in, and the only one allowed
    # to skip an order's stock check, required email and address rules.
    #
    # An order already imported is found through its external reference. It is
    # refreshed when it still holds what the last import wrote, and skipped
    # when staff changed it in Spree since.
    #
    # Money arrives parsed: BigDecimal amounts, Time values and booleans. The
    # caller turns its own format (a CSV row, an API payload) into this shape.
    class ImportHistorical
      prepend Spree::ServiceModule::Base

      # Raised for an order the import leaves alone and reports: one staff
      # changed in Spree since it was imported.
      class Skipped < StandardError; end

      # An invalid order: the message says what to fix in the file.
      class Invalid < StandardError; end

      PAID_STATUSES = %w[paid partially_refunded refunded].freeze
      PAYMENT_STATUSES = (PAID_STATUSES + %w[partially_paid authorized voided none]).freeze
      FULFILLMENT_STATUSES = %w[fulfilled partial unfulfilled].freeze
      SNAPSHOT_KEYS = %w[payment_status fulfillment_status refunded_total canceled].freeze
      DEFAULT_REFERENCE_SYSTEM = 'import'.freeze

      # The statuses Orders::UpdateStatuses derived once the order was written,
      # not the file's: a voided order derives `none`, and a canceled, fully
      # refunded one `voided`. Comparing against the file would skip those on
      # every re-import.
      #
      # @param order [Spree::Order]
      # @return [Hash{String => Object}]
      def self.snapshot(order)
        order.reload
        {
          'payment_status' => order.payment_status,
          'fulfillment_status' => order.fulfillment_status,
          'refunded_total' => order.refunds.completed_or_unset.sum(:amount).to_d.to_s('F'),
          'canceled' => order.canceled?
        }
      end

      # Whether staff changed an imported order in Spree since an import last
      # wrote it: its statuses no longer hold what that import recorded.
      #
      # @param order [Spree::Order]
      # @return [Boolean]
      def self.changed_since_import?(order)
        recorded = order.external_references.map { |reference| reference.metadata.to_h.slice(*SNAPSHOT_KEYS) }.
                   find { |metadata| metadata.size == SNAPSHOT_KEYS.size }
        recorded.nil? || recorded != snapshot(order)
      end

      # @param store [Spree::Store]
      # @param order [Hash] order-level values: number, placed_at, and the
      #   optional source_id, email, currency, payment_status,
      #   fulfillment_status, canceled_at, note, tags, channel, market,
      #   shipping_total, shipping_method, discount_code, discount_total,
      #   taxes ([{ name:, amount: }]), tax_included, total, paid_total,
      #   refunded_total, payment_reference, bill_address, ship_address
      # @param lines [Array<Hash>] sku, name, quantity, price, and the optional
      #   discount, taxable, fulfillment_status
      # @param import [Spree::Import] the import writing it, which marks the order as imported
      # @param reference_system [String] the external reference's system
      # @param payment_method [Spree::PaymentMethod, nil] the store method the
      #   payment's provider maps to; nil records the payment only
      # @param channel [Spree::Channel, nil] used when the order names none
      # @param market [Spree::Market, nil] used when the order names none
      # @return [Spree::ServiceModule::Result] value is
      #   `{ order:, outcome: :created | :refreshed | :unchanged }`
      def call(store:, import:, order:, lines:, reference_system: DEFAULT_REFERENCE_SYSTEM,
               payment_method: nil, channel: nil, market: nil)
        @store = store
        @attrs = order.to_h.symbolize_keys
        @lines = Array(lines).map { |line| line.to_h.symbolize_keys }
        @import = import
        @reference_system = reference_system.presence || DEFAULT_REFERENCE_SYSTEM
        @mapped_payment_method = payment_method
        @default_channel = channel
        @default_market = market

        Spree::Events.disable do
          ApplicationRecord.transaction(requires_new: true) do
            reference = existing_reference
            outcome = reference ? refresh(reference) : create_order
            success(order: @order, outcome: outcome)
          end
        end
      rescue Invalid => e
        failure(nil, e.message)
      end

      private

      attr_reader :store, :attrs, :lines, :import

      def number
        @number ||= attrs[:number].to_s.strip.delete_prefix('#').strip
      end

      def external_id
        attrs[:source_id].to_s.strip.presence || number
      end

      def existing_reference
        Spree::ExternalReference.find_by(
          store: store, system: Spree::ExternalReference.normalize_system(@reference_system),
          external_id: external_id, resource_type: 'Spree::Order'
        )
      end

      # -- Creating ------------------------------------------------------------

      def create_order
        validate!
        @order = build_order
        @order.save!
        write_addresses
        line_items = write_line_items
        write_fulfillments(line_items)
        write_discounts(line_items)
        write_taxes(line_items)
        recalculate_totals
        reconcile!
        place
        write_payment
        recalculate_totals
        Spree.order_update_statuses_service.call(order: @order)
        @order.set_external_id(@reference_system, external_id, metadata: snapshot)
        :created
      end

      def validate!
        invalid!(:number_required) if number.blank?
        invalid!(:placed_at_required) if attrs[:placed_at].blank?
        invalid!(:no_lines) if lines.empty?
        invalid!(:number_taken, number: number) if Spree::Order.unscoped.exists?(number: number)
        invalid!(:unknown_payment_status, value: payment_status) unless PAYMENT_STATUSES.include?(payment_status)
        invalid!(:unknown_fulfillment_status, value: fulfillment_status) unless FULFILLMENT_STATUSES.include?(fulfillment_status)
        invalid!(:paid_total_required) if payment_status == 'partially_paid' && attrs[:paid_total].nil?
        invalid!(:line_fulfillment_status_required) if fulfillment_status == 'partial' && lines.none? { |line| line[:fulfillment_status].present? }
        invalid!(:unknown_currency, value: currency) if ::Money::Currency.find(currency).nil?
      end

      def build_order
        store.orders.new(
          number: number,
          currency: currency,
          email: attrs[:email].to_s.strip.presence,
          customer: find_customer,
          channel: resolve_channel,
          market: market,
          locale: market&.default_locale,
          customer_note: attrs[:note].to_s.strip.presence,
          tag_list: attrs[:tags].to_s,
          import: import,
          created_at: attrs[:placed_at],
          skip_market_resolution: true
        )
      end

      def currency
        @currency ||= (attrs[:currency].presence || market&.currency || store.default_currency).to_s.strip.upcase
      end

      def payment_status
        @payment_status ||= attrs[:payment_status].to_s.strip.downcase.presence || 'none'
      end

      def fulfillment_status
        @fulfillment_status ||= normalize_fulfillment(attrs[:fulfillment_status]) || 'unfulfilled'
      end

      def normalize_fulfillment(value)
        value = value.to_s.strip.downcase.presence
        value == 'partially_fulfilled' ? 'partial' : value
      end

      # Customers are imported first, from their own file, so an order only
      # links one that exists. Without one it is a guest order.
      def find_customer
        email = attrs[:email].to_s.strip.downcase
        return if email.blank?

        Spree.customer_class.where(Spree.customer_class.arel_table[:email].lower.eq(email)).first
      end

      def resolve_channel
        name = attrs[:channel].to_s.strip
        return @default_channel || store.default_channel if name.blank?

        store.channels.find_by(code: name.parameterize(separator: '_')) ||
          store.channels.find_by(name: name) ||
          invalid!(:unknown_channel, name: name)
      end

      def market
        @market ||= resolve_market
      end

      def resolve_market
        name = attrs[:market].to_s.strip
        return @default_market || store.default_market if name.blank?

        store.markets.find_by(name: name) || invalid!(:unknown_market, name: name)
      end

      # Saved without the store's required-field rules: old data often lacks a
      # phone, a postal code or a street, and a point-of-sale order has no
      # address at all.
      def write_addresses
        bill = build_address(attrs[:bill_address])
        ship = build_address(attrs[:ship_address])
        @order.update_columns(bill_address_id: bill&.id, ship_address_id: ship&.id)
      end

      def build_address(values)
        values = values.to_h.symbolize_keys.transform_values { |value| value.to_s.strip.presence }.compact
        return if values.except(:country_code).empty?

        first_name = values[:first_name]
        last_name = values[:last_name]
        first_name, last_name = values[:name].split(' ', 2) if first_name.blank? && last_name.blank? && values[:name]

        address = Spree::Address.new(
          first_name: first_name, last_name: last_name, company: values[:company],
          address1: values[:address1], address2: values[:address2], city: values[:city],
          postal_code: values[:postal_code], phone: values[:phone],
          country_code: values[:country_code], state_code: values[:state_code]
        )
        address.country_code = nil if address.country_code.present? && Spree::Country.by_iso(address.country_code).nil?
        address.state_code = nil if address.state_code.present? && address.state.nil?
        address.save!(validate: false)
        address
      end

      def write_line_items
        lines.map do |line|
          quantity = line[:quantity].is_a?(Integer) ? line[:quantity] : Integer(line[:quantity].to_s.strip, 10, exception: false)
          invalid!(:invalid_quantity, name: line_label(line), value: line[:quantity]) unless quantity&.positive?

          @order.line_items.create!(
            variant: find_variant(line), quantity: quantity, price: line[:price],
            currency: currency, skip_tax_estimation: true, price_resolved: true
          )
        end
      end

      # By SKU; then, for a line with none, by a product with exactly that name
      # and a variant with those option values. Anything ambiguous is not a
      # match, and a line matching nothing gets an archived placeholder.
      def find_variant(line)
        sku = line[:sku].to_s.strip
        return variant_by_sku(sku) || placeholder_for(line, sku) if sku.present?

        variant_by_name(line) || placeholder_for(line, nil)
      end

      def variant_by_sku(sku)
        matches = Spree::Variant.joins(:product).where(Spree::Product.table_name => { store_id: store.id }).
                  where(Spree::Variant.arel_table[:sku].lower.eq(sku.downcase)).limit(2).to_a
        matches.one? ? matches.first : nil
      end

      def variant_by_name(line)
        product_name = line[:product_name].to_s.strip.presence || line[:name].to_s.strip
        return if product_name.blank?

        products = Spree::Product.i18n.where(name: product_name).where(store_id: store.id).limit(2).to_a
        return unless products.one?

        product = products.first
        title = line[:variant_title].to_s.strip
        return product.default_variant if title.blank? && product.variants.count <= 1

        candidates = product.variants.includes(:option_values).select do |variant|
          variant.option_values.map(&:presentation).join(' / ').casecmp?(title)
        end
        candidates.one? ? candidates.first : nil
      end

      def placeholder_for(line, sku)
        Spree::Products::ImportedPlaceholder.find_or_create_for(
          store: store, sku: sku, name: line[:name], price: line[:price], currency: currency
        )
      end

      def line_label(line)
        line[:sku].presence || line[:name]
      end

      # A fulfilled order ships whole, an unfulfilled one waits to be shipped
      # from Spree, and a partially fulfilled one gets both: the lines marked
      # fulfilled ship, the rest wait. Shipping is the cost of the shipped one,
      # or of the only one. No stock moves either way.
      def write_fulfillments(line_items)
        shipped, pending =
          case fulfillment_status
          when 'fulfilled' then [line_items, []]
          when 'unfulfilled' then [[], line_items]
          else
            line_items.each_with_index.partition { |_, index| normalize_fulfillment(lines[index][:fulfillment_status]) == 'fulfilled' }.
          map { |pairs| pairs.map(&:first) }
          end

        @shipped_fulfillment = build_fulfillment(shipped, status: 'fulfilled', cost: shipping_total) if shipped.any?
        @pending_fulfillment = build_fulfillment(pending, status: 'unfulfilled', cost: shipped.any? ? 0 : shipping_total) if pending.any?
      end

      def build_fulfillment(line_items, status:, cost:)
        fulfillment = @order.fulfillments.create!(
          stock_location: store.default_stock_location, cost: cost, status: status,
          fulfilled_at: (attrs[:placed_at] if status == 'fulfilled'), address_id: @order.ship_address_id
        )
        line_items.each do |line_item|
          fulfillment.fulfillment_items.create!(
            order: @order, line_item: line_item, variant_id: line_item.variant_id, quantity: line_item.quantity,
            status: status == 'fulfilled' ? 'shipped' : 'on_hand'
          )
        end
        method = delivery_method
        fulfillment.delivery_rates.create!(delivery_method: method, selected: true, cost: cost) if method
        fulfillment
      end

      def delivery_method
        return @delivery_method if defined?(@delivery_method)

        name = attrs[:shipping_method].to_s.strip
        @delivery_method = name.presence && store.delivery_methods.find_by(name: name)
      end

      def shipping_total
        attrs[:shipping_total] || BigDecimal('0')
      end

      # The fulfillment that carries order-level money no line can: the shipped
      # one when the order has two.
      def order_level_fulfillment
        @shipped_fulfillment || @pending_fulfillment
      end

      # A line's own discount is its share of the order's. Only the part of the
      # order's total that no line carries, such as a shipping discount, is
      # written at order level, or every discount would count twice.
      def write_discounts(line_items)
        line_items.each_with_index do |line_item, index|
          amount = lines[index][:discount]
          add_discount(line_item: line_item, amount: amount) if amount&.positive?
        end

        return if attrs[:discount_total].nil?

        remainder = attrs[:discount_total] - lines.sum { |line| line[:discount] || 0 }
        invalid!(:line_discounts_exceed_total, lines: lines.sum { |line| line[:discount] || 0 }, total: attrs[:discount_total]) if remainder.negative?
        add_discount(fulfillment: order_level_fulfillment, amount: remainder) if remainder.positive?
      end

      def add_discount(amount:, line_item: nil, fulfillment: nil)
        code = attrs[:discount_code].to_s.strip.presence
        Spree::Discount.create!(
          order: @order, line_item: line_item, fulfillment: fulfillment, kind: 'promotion', amount: -amount,
          code: code, label: code || I18n.t('spree.import_historical_order.discount_label')
        )
      end

      # Most exports give tax per order, while a tax line belongs to a line or
      # a fulfillment. Each tax is split across the taxable lines in proportion
      # to their amounts, so the order's tax is exact and the split per line an
      # estimate. With no line to carry it, it goes on the fulfillment.
      def write_taxes(line_items)
        taxable = line_items.each_with_index.reject { |_, index| lines[index][:taxable] == false }
        weights = taxable.map { |line_item, index| line_item.amount - (lines[index][:discount] || 0) }
        carriers = taxable.map(&:first)
        if weights.sum <= 0
          carriers = []
          weights = []
        end

        Array(attrs[:taxes]).each do |tax|
          tax = tax.to_h.symbolize_keys
          amount = tax[:amount]
          next if amount.nil? || amount.zero?

          name = tax[:name].to_s.strip.presence || I18n.t('spree.import_historical_order.tax_label')
          if carriers.empty?
            add_tax_line(fulfillment: order_level_fulfillment, amount: amount, label: name)
          else
            Spree::Adjusters::LargestRemainder.apportion(amount, weights, currency).zip(carriers).each do |share, line_item|
              add_tax_line(line_item: line_item, amount: share, label: name) unless share.zero?
            end
          end
        end
      end

      def add_tax_line(amount:, label:, line_item: nil, fulfillment: nil)
        Spree::TaxLine.create!(
          order: @order, line_item: line_item, fulfillment: fulfillment, amount: amount, rate: 0,
          label: label, included: attrs[:tax_included] == true
        )
      end

      def recalculate_totals
        Spree.order_recalculate_totals_workflow.call(order: @order, resum_only: true)
        @order.reload
      end

      # Lines plus shipping, less discounts, plus any tax not already in the
      # prices, must make the file's total to within one minor unit. A silent
      # mismatch would put wrong revenue into every report.
      def reconcile!
        return if attrs[:total].nil?

        computed = @order.item_total + @order.delivery_total + @order.discounts.sum(:amount) + @order.additional_tax_total
        tolerance = Spree::Money::Rounding.from_minor_units(1, currency)
        return if (computed - attrs[:total]).abs <= tolerance

        invalid!(:total_mismatch, computed: computed.to_s('F'), total: attrs[:total].to_s('F'))
      end

      def place
        changes = { status: 'placed', completed_at: attrs[:placed_at], created_at: attrs[:placed_at] }
        if attrs[:canceled_at].present?
          changes.merge!(status: 'canceled', canceled_at: attrs[:canceled_at])
          @pending_fulfillment&.update_columns(status: 'canceled')
        end
        @order.update_columns(changes)
      end

      # One payment, in the state its payment status describes. An old
      # authorization is always record-only: it has long expired, and shipping
      # or canceling the order would otherwise ask the provider to capture or
      # void it. Payments with no usable reference are record-only too.
      def write_payment
        return if %w[none].include?(payment_status)

        amount = payment_status == 'partially_paid' ? attrs[:paid_total] : @order.total
        status = { 'authorized' => 'pending', 'voided' => 'void' }.fetch(payment_status, 'completed')
        mapped = mapped_payment_method if payment_status != 'authorized'

        @payment = @order.payments.new(
          payment_method: mapped || imported_payment_method, amount: amount, status: status,
          response_code: (attrs[:payment_reference].to_s.strip if mapped),
          created_at: attrs[:placed_at]
        )
        @payment.skip_source_requirement = true
        @payment.save!

        # A refunded order with no refunded total gave everything back.
        refunded = attrs[:refunded_total] || (amount if payment_status == 'refunded')
        record_refund(refunded) if %w[refunded partially_refunded].include?(payment_status)
      end

      def mapped_payment_method
        return if @mapped_payment_method.nil? || attrs[:payment_reference].to_s.strip.blank?

        @mapped_payment_method
      end

      def imported_payment_method
        @imported_payment_method ||= Spree::PaymentMethod::Imported.for_store(store)
      end

      # Recorded only: the money went back through the old store.
      def record_refund(amount)
        return if amount.nil? || amount <= 0

        payment = @payment || @order.payments.completed.order(:id).last
        invalid!(:refund_without_payment) if payment.nil? || !payment.completed?
        invalid!(:refund_exceeds_payment, refunded: amount.to_s('F'), paid: payment.amount.to_s('F')) if amount > payment.credit_allowed

        Spree::Refund.create!(
          payment: payment, order: @order, amount: amount, status: 'completed', transaction_id: 'imported',
          reason: Spree::RefundReason.return_processing_reason(store)
        )
      end

      # -- Refreshing ----------------------------------------------------------

      # What the import last wrote on an order is kept on its reference. An
      # order still holding those values gets the file's new ones; one staff
      # changed in Spree since is skipped and reported.
      def refresh(reference)
        @order = reference.resource
        invalid!(:number_taken, number: number) unless @order.is_a?(Spree::Order)
        if snapshot != reference.metadata.to_h.slice(*SNAPSHOT_KEYS)
          raise Skipped,
                I18n.t('spree.import_historical_order.changed_in_spree',
                       number: @order.number)
        end

        before = snapshot
        refresh_payment
        refresh_fulfillment
        refresh_refund
        refresh_cancellation
        Spree.order_update_statuses_service.call(order: @order)
        @order.reload
        return :unchanged if snapshot == before

        reference.update!(metadata: reference.metadata.to_h.merge(snapshot))
        :refreshed
      end

      # An order the last export showed unpaid gets the payment it now has.
      def refresh_payment
        @payment = @order.payments.order(:id).last
        if @payment.nil?
          write_payment
        elsif PAID_STATUSES.include?(payment_status) && @payment.pending?
          @payment.update_columns(status: 'completed', updated_at: Time.current)
        end
        recalculate_totals
      end

      def refresh_fulfillment
        pending = @order.fulfillments.where(status: 'unfulfilled').to_a
        return if pending.empty?

        case fulfillment_status
        when 'fulfilled'
          pending.each { |fulfillment| ship(fulfillment, fulfillment.fulfillment_items.to_a) }
        when 'partial'
          # In the order they were written, which is the file's: lines written
          # in one transaction can share a created_at.
          shipped_line_ids = @order.line_items.reorder(:id).each_with_index.filter_map do |line_item, index|
            line_item.id if lines[index] && normalize_fulfillment(lines[index][:fulfillment_status]) == 'fulfilled'
          end
          pending.each do |fulfillment|
            items = fulfillment.fulfillment_items.select { |item| shipped_line_ids.include?(item.line_item_id) }
            next if items.empty?

            if items.size == fulfillment.fulfillment_items.size
              ship(fulfillment, items)
            else
              split = @order.fulfillments.create!(stock_location: fulfillment.stock_location, cost: 0, status: 'unfulfilled',
                                                  address_id: fulfillment.address_id)
              Spree::FulfillmentItem.where(id: items.map(&:id)).update_all(fulfillment_id: split.id)
              ship(split, split.fulfillment_items.reload.to_a)
            end
          end
        end
      end

      def ship(fulfillment, items)
        Spree::FulfillmentItem.where(id: items.map(&:id)).update_all(status: 'shipped', updated_at: Time.current)
        fulfillment.update_columns(status: 'fulfilled', fulfilled_at: Time.current, updated_at: Time.current)
      end

      def refresh_refund
        target = attrs[:refunded_total]
        return if target.nil?

        difference = target - @order.refunds.completed_or_unset.sum(:amount)
        record_refund(difference) if difference.positive?
        recalculate_totals
      end

      def refresh_cancellation
        return if attrs[:canceled_at].blank? || @order.canceled?

        @order.update_columns(status: 'canceled', canceled_at: attrs[:canceled_at], updated_at: Time.current)
        @order.fulfillments.where(status: 'unfulfilled').update_all(status: 'canceled', updated_at: Time.current)
      end

      def snapshot
        self.class.snapshot(@order)
      end

      def invalid!(key, **)
        raise Invalid, I18n.t("spree.import_historical_order.errors.#{key}", **)
      end
    end
  end
end
