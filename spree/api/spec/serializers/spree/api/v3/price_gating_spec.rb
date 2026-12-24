require 'spec_helper'

# The prices_hidden gate injects a +hide_prices+ serializer param. These specs
# guard that the cart / order / line-item money surface — and every nested
# record embedded in it — honors it, so a guest can't recover a hidden catalog
# price through the cart, order, or any of their nested serializers.
RSpec.describe 'v3 Store serializer price gating' do
  use_record_fixtures

  let(:store) do
    @default_store || Spree::Store.create!(
      name: 'Other Store 1',
      code: 'other-1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      default: true
    )
  end
  let(:order) { spree_orders(:draft) }

  # Derives the currency from the record so nested-serializer examples don't
  # have to build the (expensive) order fixture just to read its currency.
  def serialize(serializer, record = order, hide:)
    currency = record.respond_to?(:currency) ? record.currency : store.default_currency
    JSON.parse(
      serializer.new(record, params: { store: store, currency: currency, hide_prices: hide }).to_h.to_json
    )
  end

  # A purchase split into one order for each seller, with its item and the parcel that ships it.
  def create_split_checkout
    group = Spree::OrderGroup.create!(store: store, customer: spree_customers(:sam), currency: 'USD', email: 'sam@example.com')
    spree_orders(:draft, :other_draft).zip(spree_sellers(:northwind, :lakeside)) do |order, seller|
      order.update!(order_group: group, seller: seller, customer: group.customer, status: 'placed', completed_at: Time.current)
      order.line_items.each { |line_item| line_item.update_columns(seller_id: seller.id) }
    end
    group.tap { group.orders.reload }
  end

  describe Spree::Api::V3::CartSerializer do
    let(:cart) { spree_carts(:filled) }

    it 'nulls totals, store-credit, and nested line-item prices for gated guests' do
      hash = serialize(described_class, cart, hide: true)

      expect(hash['total']).to be_nil
      expect(hash['display_total']).to be_nil
      expect(hash['item_total']).to be_nil
      expect(hash['store_credit_total']).to be_nil
      hash['items'].each do |li|
        expect(li['price']).to be_nil
        expect(li['display_price']).to be_nil
        expect(li['total']).to be_nil
      end
    end

    # A threshold and a shortfall are amounts. A storefront hiding prices from
    # guests must not hand them "$180 short of $500" instead.
    context 'with an order minimum in force' do
      let(:customer) { spree_customers(:jane) }
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }

      before do
        Spree::CompanyMembership.create!(company: company, customer: customer)
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        Spree::CatalogOrderMinimum.create!(catalog: catalog, currency: cart.currency, amount: 500)
        cart.update!(customer: customer, company: company)
        Spree::Current.store = store
        Spree::Current.reset_catalog_memos
      end

      it 'nulls the threshold and shortfall for gated guests' do
        hash = serialize(described_class, cart.reload, hide: true)

        expect(hash['order_minimum']).to be_nil
        expect(hash['order_minimum_shortfall']).to be_nil
        expect(hash['below_order_minimum']).to be_nil
        expect(hash['requirements'].map { |r| r['code'] }).not_to include('order_minimum_not_met')
      end

      it 'states the threshold and shortfall when not gated' do
        hash = serialize(described_class, cart.reload, hide: false)

        expect(hash['order_minimum']).to eq('500.00')
        # What is left to add, so the cart's own items count against it.
        expect(hash['order_minimum_shortfall']).to eq(Spree::Money::Rounding.format(500 - cart.item_total, 'USD'))
        expect(hash['below_order_minimum']).to be(true)
        expect(hash['requirements'].map { |r| r['code'] }).to include('order_minimum_not_met')
      end
    end

    it 'serializes money fields normally when not gated' do
      hash = serialize(described_class, cart, hide: false)

      expect(hash['total']).to be_present
      expect(hash['items'].first['price']).to be_present
    end

    it 'nulls fee amounts and the fee total for gated guests' do
      Spree::Fee.create!(cart: cart, order: nil, amount: 7, label: 'Import duty', kind: 'duty')

      hash = serialize(described_class, cart.reload, hide: true)

      expect(hash['fee_total']).to be_nil
      expect(hash['fees'].first['amount']).to be_nil
      expect(hash['fees'].first['display_amount']).to be_nil
    end

    it 'itemizes fees so a storefront can show duties broken out' do
      Spree::Fee.create!(cart: cart, order: nil, amount: 7, label: 'Import duty', kind: 'duty')

      hash = serialize(described_class, cart.reload, hide: false)

      expect(hash['fee_total']).to be_present
      expect(hash['fees'].first).to include('label' => 'Import duty', 'kind' => 'duty')
      expect(hash['fees'].first['amount']).to be_present
    end
  end

  describe Spree::Api::V3::OrderSerializer do
    it 'nulls totals and store credit for gated guests' do
      hash = serialize(described_class, hide: true)

      expect(hash['total']).to be_nil
      expect(hash['display_total']).to be_nil
      expect(hash['store_credit_total']).to be_nil
      expect(hash['display_store_credit_total']).to be_nil
    end

    it 'serializes totals when not gated' do
      expect(serialize(described_class, hide: false)['total']).to be_present
    end

    it 'keeps fees itemized after placement' do
      Spree::Fee.create!(order: order, amount: 7, label: 'Import duty', kind: 'duty')

      hash = serialize(described_class, order.reload, hide: false)

      expect(hash['fee_total']).to be_present
      expect(hash['fees'].first).to include('label' => 'Import duty', 'kind' => 'duty')
    end
  end

  describe Spree::Api::V3::OrderGroupSerializer do
    let(:group) { create_split_checkout }

    before do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: nil,
        order_group: group,
        amount: group.reload.total,
        status: 'completed'
      )
    end

    it 'nulls the summary and the payment amounts for gated guests' do
      hash = serialize(described_class, Spree::OrderGroup.find(group.id), hide: true)

      expect(hash.values_at('total', 'amount_due', 'store_credit_total', 'gift_card_total')).to all(be_nil)
      expect(hash['payments'].map { |payment| payment['amount'] }).to eq([nil])
    end

    # Written as every other amount is: to the currency's decimals.
    it 'writes the store credit total as canonical money when not gated' do
      hash = serialize(described_class, Spree::OrderGroup.find(group.id), hide: false)

      expect(hash['store_credit_total']).to eq('0.00')
      expect(hash['amount_due']).to eq('0.00')
    end
  end

  # Nested records embedded in a cart/order must honor hide_prices too, so a
  # gated guest can't recover amounts through discounts, payments, fulfillments,
  # or an applied gift card.
  describe 'nested cart/order serializers' do
    describe Spree::Api::V3::PaymentSerializer do
      let(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-2'
        )
      end

      it 'nulls the amount for gated guests' do
        hash = serialize(described_class, payment, hide: true)

        expect(hash['amount']).to be_nil
        expect(hash['display_amount']).to be_nil
      end

      it 'serializes the amount when not gated' do
        expect(serialize(described_class, payment, hide: false)['amount']).to be_present
      end
    end

    describe Spree::Api::V3::FulfillmentSerializer do
      let(:shipment) { spree_fulfillments(:empty_parcel) }

      it 'nulls every money field for gated guests' do
        hash = serialize(described_class, shipment, hide: true)

        %w[cost display_cost total display_total
           discount_total display_discount_total
           additional_tax_total display_additional_tax_total
           included_tax_total display_included_tax_total
           tax_total display_tax_total].each do |field|
          expect(hash[field]).to be_nil, "expected #{field} to be nil"
        end
      end

      it 'serializes the cost when not gated' do
        expect(serialize(described_class, shipment, hide: false)['cost']).to be_present
      end
    end

    describe Spree::Api::V3::GiftCardSerializer do
      let(:gift_card) { Spree::GiftCard.create!(amount: 10) }

      it 'nulls every balance field for gated guests' do
        hash = serialize(described_class, gift_card, hide: true)

        %w[amount amount_used amount_authorized amount_remaining
           display_amount display_amount_used display_amount_remaining].each do |field|
          expect(hash[field]).to be_nil, "expected #{field} to be nil"
        end
      end

      it 'serializes balances when not gated' do
        expect(serialize(described_class, gift_card, hide: false)['amount']).to be_present
      end
    end

    describe Spree::Api::V3::AppliedPromotionSerializer do
      # The record is a lightweight applied-promotion presenter responding to
      # the money methods; a struct keeps the gating assertion factory-free.
      let(:applied_promotion) do
        Struct.new(:name, :description, :code, :amount, :display_amount, :promotion, :currency, keyword_init: true).new(
          name: 'Promo', description: nil, code: 'SAVE10', amount: '5.0', display_amount: '$5.00', promotion: nil,
          currency: 'USD'
        )
      end

      it 'nulls the amount for gated guests' do
        hash = serialize(described_class, applied_promotion, hide: true)

        expect(hash['amount']).to be_nil
        expect(hash['display_amount']).to be_nil
      end

      it 'serializes the amount when not gated' do
        expect(serialize(described_class, applied_promotion, hide: false)['amount']).to be_present
      end
    end

    describe Spree::Api::V3::DiscountSerializer do
      let(:discount) do
        Struct.new(:label, :kind, :code, :value, :value_type, :amount, :display_amount,
                   :promotion, :line_item, :fulfillment, :currency, keyword_init: true).new(
          label: 'Promo', kind: 'promotion', code: 'SAVE10', value: '10.0', value_type: 'flat',
          amount: '-5.0', display_amount: '-$5.00', promotion: nil, line_item: nil, fulfillment: nil, currency: 'USD'
        )
      end

      it 'nulls the amount for gated guests' do
        hash = serialize(described_class, discount, hide: true)

        expect(hash['amount']).to be_nil
        expect(hash['display_amount']).to be_nil
      end

      it 'serializes the amount when not gated' do
        expect(serialize(described_class, discount, hide: false)['amount']).to be_present
      end
    end
  end
end
